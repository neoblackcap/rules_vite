const { readFileSync, readdirSync, symlinkSync, mkdirSync, existsSync, lstatSync } = require('fs');
const { pathToFileURL } = require('url');
const { join, dirname, resolve, basename } = require('path');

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

function packageNameFromStoreDir(entry) {
  if (entry.startsWith('@')) {
    const rest = entry.slice(1);
    const at = rest.indexOf('@');
    return '@' + rest.slice(0, at).replace('+', '/');
  }
  return entry.split('@')[0];
}

function pathExists(p) {
  try {
    lstatSync(p);
    return true;
  } catch (e) {
    return false;
  }
}

function linkStorePackages(storeDir, nmDir) {
  // Some rules_js store layouts link packages via a shared "s" directory.
  // Recreate it if absent so internal links resolve.
  const sharedDir = join(storeDir, 's');
  if (!pathExists(sharedDir)) {
    try {
      symlinkSync(storeDir, sharedDir);
    } catch (e) {
      // Store dir may be a symlink in the sandbox; skip
    }
  }

  for (const entry of readdirSync(storeDir)) {
    const pkgName = packageNameFromStoreDir(entry);
    const pkgDir = join(storeDir, entry, 'node_modules', pkgName);
    if (!existsSync(pkgDir)) {
      continue;
    }
    const link = join(nmDir, pkgName);
    if (pathExists(link)) {
      continue;
    }
    mkdirSync(dirname(link), { recursive: true });
    symlinkSync(pkgDir, link);
  }
}

function linkNodeModules(configFilePath, storeDir, userPackages = []) {
  const projectDir = dirname(configFilePath);
  const nmDir = join(projectDir, 'node_modules');

  if (!pathExists(nmDir)) {
    mkdirSync(nmDir, { recursive: true });
  }

  // Toolchain store first (vite + its transitive deps), then user packages
  // storeDir is bin-relative (relative to cwd = bin dir)
  // userPackages dirs are execroot-relative (include bazel-out/...)
  linkStorePackages(storeDir, nmDir);
  for (const pkg of userPackages) {
    const link = join(nmDir, pkg.name);
    if (pathExists(link)) {
      continue;
    }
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
  // (rollup, esbuild, ...) resolve their deps at require time.
  linkNodeModules(args.config, args.storeDir, args.userPackages || []);

  // Run vite the way it is normally invoked: cwd at the project root (the
  // config file's directory).
  const configAbs = resolve(args.config);
  process.chdir(dirname(configAbs));

  // Make require('vite') resolve from the project's node_modules
  const nmDir = join(dirname(configAbs), 'node_modules');
  const existingNodePath = process.env.NODE_PATH || '';
  process.env.NODE_PATH = existingNodePath ? existingNodePath + ':' + nmDir : nmDir;
  require('module').Module._initPaths();

  const vite = require('vite');

  // Load the config file ourselves and hand the resolved object to vite.
  // configFile: false is essential: otherwise resolveConfig would re-read
  // the same file from disk and merge it with this object, duplicating
  // every plugin instance.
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
