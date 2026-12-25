#!/usr/bin/env node
'use strict';

// Source of truth: development-policies/skills/mobile-app-production/scripts
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const codes =
  'AUD BBD BMD BND BSD BZD CAD FJD GYD HKD JMD KYD LRD NAD NZD SBD SGD SRD TTD TWD USD XCD'.split(
    ' ',
  );
const local = 'scripts/verify-shop-currency.cjs';
const manifest = 'scripts/shop-currency.json';

function check(ok, message) {
  if (!ok) throw new Error(message);
}

function bun(root) {
  if (process.env.BUN_EXECUTABLE) return process.env.BUN_EXECUTABLE;
  // Reuse the project's pinned Windows tool when Bun is not on PATH.
  for (const rel of [
    '.expo/maintenance-bun-1.4.2/package/bin/bun.exe',
    '.expo/tools/bun-1.4.2/bun-windows-x64/bun.exe',
  ]) {
    const exe = path.join(root, rel);
    if (process.platform === 'win32' && fs.existsSync(exe)) return exe;
  }
  return 'bun';
}

function run(root, runner, test) {
  const windows = process.platform === 'win32';
  const args = {
    node: [process.execPath, '--test', '--test-reporter=tap', test],
    script: [process.execPath, test],
    jest: [
      process.execPath,
      'node_modules/jest/bin/jest.js',
      '--runInBand',
      '--no-cache',
      '--runTestsByPath',
      test,
    ],
    bun: [bun(root), 'test', '--isolate', test],
    flutter: ['flutter', 'test', '--no-pub', '--reporter', 'expanded', test],
  };
  check(Object.hasOwn(args, runner), 'Unknown Shop test runner');
  const command = args[runner];
  // Only fixed flags and a validated relative file name enter cmd.exe.
  if (windows && runner === 'flutter')
    command.unshift('cmd.exe', '/d', '/s', '/c');
  const [bin, ...argv] = command;
  const result = spawnSync(bin, argv, {
    cwd: root,
    encoding: 'utf8',
    timeout: 180000,
    maxBuffer: 4194304,
    env: { ...process.env, SHOP_CURRENCY_PROOF: '1', CI: '1', NO_COLOR: '1' },
  });
  if (result.error) throw result.error;
  const output = result.stdout + '\n' + result.stderr;
  check(result.status === 0, runner + ' failed: ' + output.slice(-1500));
  const observed = new Set();
  for (const [, code, label] of output.matchAll(
    /SHOP_PRICE_OK:([A-Z]{3}):([^\s]+)/g,
  )) {
    if (!codes.includes(code)) continue;
    check(label === code.slice(0, 2) + '$1.99', code + ' received ' + label);
    observed.add(code);
  }
  const missing = codes.filter(code => !observed.has(code));
  check(
    !missing.length,
    'Missing executed $1.99 assertions: ' + missing.join(', '),
  );
  check(
    !/\b[1-9]\d* (?:skipped|todo|pending)\b|# (?:skipped|todo) [1-9]|\+\d+ ~[1-9]/i.test(
      output,
    ),
    'Skipped Shop checks',
  );
}

function verify(root, qa) {
  const file = rel => {
    check(
      typeof rel === 'string' &&
        /^[\w./-]+$/.test(rel) &&
        !rel.startsWith('-') &&
        !rel.startsWith('/') &&
        !rel.split('/').includes('..'),
      'Invalid relative path: ' + rel,
    );
    return fs
      .readFileSync(path.join(root, rel), 'utf8')
      .replace(/^\uFEFF/, '')
      .replace(/\r\n/g, '\n');
  };
  check(
    file(local) === fs.readFileSync(__filename, 'utf8').replace(/\r\n/g, '\n'),
    'Install the current Shop verifier in ' + root,
  );
  const config = JSON.parse(file(manifest));
  check(config.version === 1, 'Missing or outdated currency configuration');
  for (const platform of ['android', 'ios']) {
    const hooks = config[platform];
    check(
      Array.isArray(hooks) && hooks.length,
      'Missing ' + platform + ' preflight',
    );
    for (const [name, token] of hooks) {
      const content = file(name).replace(/^\s*(?:#|\/\/).*$/gm, '');
      check(
        /(?:verify-shop-currency|withShopCurrency)\.cjs/.test(token) &&
          content.includes(token),
        'Missing build hook: ' + name,
      );
      if (name === 'package.json') {
        check(
          JSON.parse(content).scripts?.['eas-build-post-install']?.startsWith(
            'node ' + local,
          ),
          'Missing EAS post-install hook',
        );
      }
    }
  }
  if (config.noShop === true) {
    check(
      !config.test && !config.formatter && config.reason?.trim(),
      'Missing no-Shop review',
    );
    const scan = spawnSync(
      'git',
      [
        'ls-files',
        '-co',
        '--exclude-standard',
        '-z',
        '--',
        '*.dart',
        '*.js',
        '*.ts',
        '*.jsx',
        '*.tsx',
        '*.kt',
        '*.swift',
        '*.java',
        '*.gradle*',
        'package.json',
        'pubspec.yaml',
      ],
      { cwd: root, encoding: 'utf8', maxBuffer: 8388608 },
    );
    check(scan.status === 0 && scan.stdout, 'Cannot verify no-Shop scope');
    const files = scan.stdout.split('\0').filter(Boolean);
    check(
      files.some(f => /^(?:package\.json|pubspec\.yaml)$/.test(f)),
      'Missing app manifest',
    );
    for (const name of files) {
      const source = fs.readFileSync(path.join(root, name), 'utf8');
      check(
        !/(?:^|\/)(?:shop|iap|paywall|storekit)(?:[./_]|$)/i.test(name) &&
          !/in_app_purchase|react-native-(?:iap|purchases)|expo-iap|BillingClient|StoreKit|purchaseProduct|requestPurchase|ProductDetails|ShopScreen|ProShop|RevenueCat/i.test(
            source,
          ),
        'Review possible Shop in ' + name,
      );
    }
    console.log('[Shop] N/A: ' + config.reason);
    return;
  }
  // Only price evidence is advisory. Keep installation, routing and unsafe
  // paths fatal, even when the target is a local test APK.
  try {
    verifyPrices(root, config, file);
  } catch (error) {
    if (!qa || error.message.startsWith('Invalid relative path:')) throw error;
    console.warn(
      '[Shop] QA APK only - price check failed or unverified:',
      error.message,
    );
    return 'unverified';
  }
  return 'passed';
}

function verifyPrices(root, config, file) {
  const formatter = file(config.formatter);
  const suite = file(config.test);
  check(
    suite.includes('SHOP_PRICE_OK:') && suite.includes('$1.99'),
    'Missing Shop assertions',
  );
  for (const code of codes) {
    check(
      formatter.includes(code) && suite.includes(code),
      'Missing currency: ' + code,
    );
  }
  check(
    Array.isArray(config.displays) && config.displays.length,
    'Unverified Shop display',
  );
  for (const [name, expression, count] of config.displays) {
    const source = file(name)
      .replace(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, '')
      .replace(/\s/g, '');
    check(
      expression &&
        Number.isInteger(count) &&
        count > 0 &&
        source.split(expression.replace(/\s/g, '')).length - 1 === count,
      'Check displayed quote in ' + name + ' for ' + expression,
    );
  }
  run(root, config.runner, config.test);
  console.log(
    '[Shop] PASS 22/22 dollar labels and price regression suite: ' +
      config.test,
  );
}

try {
  const args = process.argv.slice(2);
  const qa = ['--qa-apk', '--qa-apk-gradle'].includes(args[0]) && args.shift();
  const [option, dir, ...extra] = args;
  check(
    !qa ||
      ((!option || option === '--root') &&
        !process.env.EAS_BUILD_ID &&
        !process.env.EAS_BUILD_PLATFORM &&
        !process.env.GITHUB_ACTIONS),
    'Local QA APK only',
  );
  check(
    !extra.length &&
      (!option || (['--root', '--install'].includes(option) && dir)),
    'Usage: node verify-shop-currency.cjs [--root APP | --install APP]',
  );
  const root = dir ? path.resolve(dir) : path.resolve(__dirname, '..');
  if (option === '--install') {
    check(
      ['package.json', 'pubspec.yaml'].some(f =>
        fs.existsSync(path.join(root, f)),
      ),
      'Select app root',
    );
    check(
      ![manifest, local].some(f => fs.existsSync(path.join(root, f))),
      'Existing verifier or manifest: review before replacing',
    );
    fs.mkdirSync(path.join(root, 'scripts'), { recursive: true });
    fs.copyFileSync(
      __filename,
      path.join(root, local),
      fs.constants.COPYFILE_EXCL,
    );
    fs.writeFileSync(
      path.join(root, manifest),
      JSON.stringify(
        {
          version: 1,
          android: [],
          ios: [],
          formatter: '',
          displays: [],
          runner: '',
          test: '',
        },
        null,
        2,
      ) + '\n',
      { flag: 'wx' },
    );
  }
  const result = verify(root, qa) || 'not-applicable';
  if (qa === '--qa-apk-gradle') {
    const folder = path.join(root, 'android', '.gradle', 'sunny-android');
    fs.mkdirSync(folder, { recursive: true });
    fs.writeFileSync(
      path.join(folder, 'qa-shop.json'),
      JSON.stringify({ result }),
    );
  }
} catch (error) {
  console.error(
    '[Shop] 경고: 통화 검증 실패 또는 미검증으로 빌드를 중단합니다.\n' +
      error.message,
  );
  process.exitCode = 1;
}
