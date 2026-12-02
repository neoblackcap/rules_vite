const { readFileSync } = require('fs');
const { pathToFileURL } = require('url');
const { join } = require('path');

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

  // Load user config file
  const config = await loadConfig(args.config);

  // Options that the rule controls directly (override config)
  const ruleOptions = {
    logLevel: args.logLevel,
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
