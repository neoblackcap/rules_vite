const { readFileSync, readdirSync, symlinkSync, mkdirSync, existsSync, lstatSync, readlinkSync } = require('fs');
const { pathToFileURL } = require('url');
const { join, dirname, resolve, relative } = require('path');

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
// dist directory is an output of the build. The symlinks point into
// the launcher's runfiles tree, which is present for the duration of
// the action (in the sandbox) and resolves correctly there.
function linkNodeModules(configFilePath) {
  const vitePkgPath = require.resolve('vite/package.json');
  const toolNodeModules = dirname(dirname(vitePkgPath));

  const projectDir = dirname(configFilePath);
  const nmDir = join(projectDir, 'node_modules');

  if (!existsSync(nmDir)) {
    mkdirSync(nmDir, { recursive: true });
  }

  for (const entry of readdirSync(toolNodeModules)) {
    const target = join(toolNodeModules, entry);
    const link = join(nmDir, entry);
    if (existsSync(link)) {
      continue;
    }

    const stat = lstatSync(target);
    if (stat.isSymbolicLink()) {
      // Re-create pnpm-style links with a target relative to the new
      // location so they resolve inside the sandbox.
      const resolved = resolve(dirname(target), readlinkSync(target));
      symlinkSync(relative(dirname(link), resolved), link);
    } else {
      symlinkSync(target, link);
    }
  }
}

async function loadConfig(configFilePath) {
  const fullConfigFileUrl = pathToFileURL(join(process.cwd(), configFilePath));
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
  const vite = require('vite');

  // Make toolchain packages resolvable from the user's config file
  linkNodeModules(args.config);

  // Load user config file
  const config = await loadConfig(args.config);

  // Options that the rule controls directly (override config)
  const ruleOptions = {
    logLevel: args.logLevel,
    root: args.root,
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
