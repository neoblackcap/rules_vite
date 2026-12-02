const { readFileSync, readdirSync, symlinkSync, mkdirSync, existsSync } = require('fs');
const { pathToFileURL } = require('url');
const { join, dirname, resolve } = require('path');

function getFlag(flag, required = true) {
  const argvFlag = process.argv.find((arg) => arg.startsWith(`${flag}=`));
  if (!argvFlag) {
    if (required) {
      console.error(`Expected flag '${flag}' passed to launcher, but not found`);
      process.exit(1);
    }
    return;
  }
  return argvFlag.split('=')[1];
}

function getViteArgs(paramsFilePath) {
  try {
    return JSON.parse(readFileSync(paramsFilePath, { encoding: 'utf8' }));
  } catch (e) {
    console.error('Error while reading vite args param file', e);
    process.exit(1);
  }
}

// Create a node_modules directory next to the user's project (in the
// bin dir) and populate it with symlinks to the toolchain packages,
// so the config file can resolve imports like
// `import { defineConfig } from 'vite'`.
//
// This is an internal resolution aid, not a declared output: only the
// dist directory is an output of the build. Packages are linked
// directly from the rules_js store directory
// (.aspect_rules_js/<pkg>@<version>/node_modules/<pkg>), which is
// layout-independent (works for both flat and shared store layouts).
function packageNameFromStoreDir(entry) {
  if (entry.startsWith('@')) {
    // Scoped store dirs look like @scope+name@version
    const rest = entry.slice(1);
    const at = rest.indexOf('@');
    return '@' + rest.slice(0, at).replace('+', '/');
  }
  return entry.split('@')[0];
}

function findStoreDir(vitePkgPath) {
  // Walk up from the vite package root until we hit the .aspect_rules_js
  // store directory. Works regardless of whether require.resolve
  // returned the symlink path or the realpath.
  let dir = dirname(vitePkgPath);
  for (let i = 0; i < 6; i++) {
    const candidate = join(dir, '.aspect_rules_js');
    if (existsSync(candidate)) {
      return candidate;
    }
    dir = dirname(dir);
  }
  return null;
}

// The launcher runs with cwd = $(BINDIR); user store paths passed by the
// rule are execroot-relative, so resolve them against the execroot
// derived from BAZEL_BINDIR (same computation as the rules_js launcher).
function resolveExecroot() {
  const bindir = process.env.BAZEL_BINDIR;
  const cwd = process.cwd();
  if (!bindir) {
    return cwd;
  }
  const depth = bindir.split('/').filter((s) => s && s !== '.').length;
  return depth ? resolve(cwd, Array(depth).fill('..').join('/')) : cwd;
}

function toAbsolute(execrootRelativePath) {
  return join(resolveExecroot(), execrootRelativePath);
}

// Link every package found in a store directory into nmDir. Shared by the
// toolchain store (vite + its transitive deps) and user dependency stores.
function linkStorePackages(storeDir, nmDir) {
  // Some rules_js store layouts link packages via a shared "s" directory
  // (node_modules/.aspect_rules_js/s/<pkg>@<version>/...). When that
  // directory is absent, the internal links dangle; recreate it as a
  // symlink to the store directory itself so every such link resolves.
  const sharedDir = join(storeDir, 's');
  if (!existsSync(sharedDir)) {
    symlinkSync(storeDir, sharedDir);
  }

  for (const entry of readdirSync(storeDir)) {
    const pkgName = packageNameFromStoreDir(entry);
    const pkgDir = join(storeDir, entry, 'node_modules', pkgName);
    if (!existsSync(pkgDir)) {
      continue;
    }
    const link = join(nmDir, pkgName);
    if (existsSync(link)) {
      continue;
    }
    // Scoped packages (e.g. @esbuild/linux-x64) need their scope
    // directory created before the link can be placed in it.
    mkdirSync(dirname(link), { recursive: true });
    symlinkSync(pkgDir, link);
  }
}

function linkNodeModules(configFilePath, userPackages = []) {
  const vitePkgPath = require.resolve('vite/package.json');
  const storeDir = findStoreDir(vitePkgPath);
  if (!storeDir) {
    console.error('Could not locate the rules_js store directory for vite');
    process.exit(1);
  }

  const projectDir = dirname(configFilePath);
  const nmDir = join(projectDir, 'node_modules');

  if (!existsSync(nmDir)) {
    mkdirSync(nmDir, { recursive: true });
  }

  // Toolchain store first (vite + its transitive deps), then user packages
  // (execroot-relative dirs resolved against the execroot).
  linkStorePackages(storeDir, nmDir);
  for (const pkg of userPackages) {
    const link = join(nmDir, pkg.name);
    if (existsSync(link)) {
      continue;
    }
    // Scoped packages (e.g. @vitejs/plugin-vue) need their scope
    // directory created before the link can be placed in it.
    mkdirSync(dirname(link), { recursive: true });
    symlinkSync(toAbsolute(pkg.dir), link);
  }
}

async function loadConfig(configFilePath) {
  const fullConfigFileUrl = pathToFileURL(resolve(configFilePath));
  let config;
  try {
    config = await import(fullConfigFileUrl);
  } catch (e) {
    console.error(`Error while loading configuration '${fullConfigFileUrl}':\n`, e);
    process.exit(1);
  }

  if (!config.default) {
    console.error(
      `Config file '${configFilePath}' was loaded, but did not export a configuration object as default`
    );
    process.exit(1);
  }

  return config.default;
}

async function runBuild(args) {
  // Populate node_modules BEFORE requiring vite: vite's own modules
  // (rollup, esbuild, ...) resolve their deps at require time, and some
  // rules_js store layouts need the shared "s" directory repaired first.
  // User packages (from the rule's deps) are linked alongside the toolchain
  // store so app and config-time packages resolve from the project root.
  // NOTE: execroot resolution inside linkNodeModules depends on the current
  // cwd, so this must run before the chdir below.
  linkNodeModules(args.config, args.userPackages || []);

  // Run vite the way it is normally invoked: cwd at the project root (the
  // config file's directory). Tools like tailwindcss resolve their config
  // via path.resolve('./tailwind.config.ts') against the cwd, which only
  // works when the cwd is the project root.
  const configAbs = resolve(args.config);
  process.chdir(dirname(configAbs));

  const vite = require('vite');

  // Load the config file ourselves (absolute path: cwd changed above) and
  // hand the resolved object to vite. configFile: false is essential:
  // otherwise resolveConfig would re-read the same file from disk and
  // merge it with this object, duplicating every plugin instance
  // (e.g. plugin-vue would run twice per module, the second run parsing
  // the first run's output as an SFC).
  const config = await loadConfig(configAbs);

  // Options that the rule controls directly (override config)
  const ruleOptions = {
    logLevel: args.logLevel,
    configFile: false,
    root: '.',
    build: {
      ...(config.build || {}),
      outDir: args.outDir,
    },
  };

  if (args.mode) {
    ruleOptions.mode = args.mode;
  }

  // Merge: config first, then rule options override
  const mergedConfig = {
    ...config,
    ...ruleOptions,
    build: {
      ...config.build,
      ...ruleOptions.build,
    },
  };

  try {
    await vite.build(mergedConfig);
    console.log('Vite build completed successfully');
  } catch (e) {
    console.error('Vite build failed:', e);
    process.exit(1);
  }
}

const paramsFilePath = getFlag('--vite_args');
const args = getViteArgs(paramsFilePath);

runBuild(args);
