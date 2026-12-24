#!/usr/bin/env node
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const hook = 'scripts/android-optimizer.gradle';
const plugin = './plugins/withSunnyAndroidOptimizer.cjs';
const defaults = {'org.gradle.caching':'true', 'org.gradle.workers.max':'2'};
const line = kotlin => kotlin ? 'apply(from = rootProject.file("../scripts/android-optimizer.gradle"))'
  : 'apply from: rootProject.file("../scripts/android-optimizer.gradle")';

function expoHook() {
  return [
    "const {withAppBuildGradle, withGradleProperties} = require('expo/config-plugins');",
    'module.exports = config => withAppBuildGradle(withGradleProperties(config, mod => {',
    '  for (const [key,value] of Object.entries(' + JSON.stringify(defaults) + ')) {',
    "    if (!mod.modResults.some(p => p.key === key)) mod.modResults.push({type:'property',key,value});",
    '  }',
    '  return mod;',
    '}), mod => {',
    '  const file = mod.modResults;',
    "  if (!['groovy','kotlin'].includes(file.language)) throw Error('Unknown Gradle format');",
    "  const applyLine = file.language === 'kotlin' ? " + JSON.stringify(line(true)) + ' : ' + JSON.stringify(line(false)) + ';',
    "  if (!file.contents.includes(applyLine)) file.contents += '\\n' + applyLine + '\\n';",
    '  return mod;',
    '});', ''
  ].join('\n');
}

function wire(root, preview = false) {
  root = path.resolve(root);
  const reject = /world[\W_]*movie[\W_]*trailer|land[\W_]*grab[\W_]*game/i;
  if (reject.test(root) || reject.test(fs.realpathSync(root))) throw Error('Developer-managed project excluded');
  const at = name => path.join(root, name);
  const exists = name => fs.existsSync(at(name));
  const read = name => fs.readFileSync(at(name), 'utf8');
  const parse = name => JSON.parse(read(name).replace(/^\uFEFF/,''));
  const pkg = exists('package.json') ? parse('package.json') : {};
  const expo = !!(pkg.dependencies?.expo || pkg.devDependencies?.expo);
  const changes = new Map();
  function put(name, value, owned = false) {
    const file = at(name);
    for (let p = file; p !== root; p = path.dirname(p)) {
      if (fs.existsSync(p) && fs.lstatSync(p).isSymbolicLink()) throw Error('Linked target ' + name);
    }
    const old = exists(name) ? read(name) : null;
    if (old?.includes('\r\n')) value = value.replace(/\r?\n/g, '\r\n');
    if (old === value) return;
    if (owned && old !== null) throw Error('Review custom optimizer: ' + name);
    changes.set(name, {old,value});
  }
  function copy(name) {
    put('scripts/' + name, fs.readFileSync(path.join(__dirname,name),'utf8').replace(/\r\n/g,'\n'),true);
  }
  const native = ['android/app/build.gradle','android/app/build.gradle.kts'].filter(exists);
  if (native.length > 1 || (!expo && !native.length)) throw Error('Missing or ambiguous Android app module');
  copy('release_flow.py');
  copy('android-optimizer.gradle');
  if (expo) {
    const dynamic = ['app.config.js','app.config.ts'].find(f => exists(f) && /\bplugins\s*:\s*\[/.test(read(f)));
    const file = dynamic || 'app.json';
    const src = read(file);
    if (!src.includes(plugin)) {
      const pattern = dynamic ? /^([ \t]*)plugins\s*:\s*\[/gm : /^([ \t]*)"plugins"\s*:\s*\[/gm;
      if (!dynamic && (!parse(file).expo?.plugins || !src.match(pattern))) {
        const app = parse(file);
        const plugins = app.expo.plugins ?? [];
        if (!Array.isArray(plugins)) throw Error('Invalid Expo plugins in '+file);
        app.expo.plugins = [plugin, ...plugins];
        put(file,JSON.stringify(app,null,src.trim().includes('\n') ? 2 : 0)+'\n');
      } else {
        if ((src.match(pattern)||[]).length !== 1) throw Error('Review Expo plugins in '+file);
        const next = src.replace(pattern, (match,space,offset) =>
          match + '\n' + space + '  "' + plugin + '"' + (/^\s*\]/.test(src.slice(offset+match.length)) ? '' : ','));
        if (!dynamic) JSON.parse(next.replace(/^\uFEFF/,''));
        put(file,next);
      }
    }
    put(plugin,expoHook(),true);
  }
  for (const file of native) {
    const src = read(file);
    const applyLine = line(file.endsWith('.kts'));
    if (!src.includes(applyLine)) {
      if (src.includes(hook)) throw Error('Review existing hook in '+file);
      put(file,src+'\n'+applyLine+'\n');
    }
    const props = 'android/gradle.properties';
    let value = exists(props) ? read(props) : '';
    for (const [key,v] of Object.entries(defaults)) {
      if (!new RegExp('^\\s*'+key.replaceAll('.','\\.')+'[\\s=:]','m').test(value)) value += '\n'+key+'='+v+'\n';
    }
    put(props,value);
  }
  for (const name of exists('scripts') ? fs.readdirSync(at('scripts')) : []) {
    if (!/^build-(?:android(?:-[\w-]+)?|local-apk)\.ps1$/i.test(name)) continue;
    const file = 'scripts/'+name;
    let src = read(file);
    if (!/gradlew|flutter.+build|assembleRelease|bundleRelease/i.test(src)) continue;
    copy('android-optimizer.ps1');
    if (src.includes('Start-SunnyAndroidSession')) {
      if (!src.includes('Stop-SunnyAndroidSession')) throw Error('Incomplete session in '+file);
      continue;
    }
    const start = src.search(/^\$ErrorActionPreference\s*=/mi);
    if (start < 0) throw Error('Review PowerShell parameters in '+file);
    const before = src.slice(0,start);
    const cap = /\[int\]\s*\$GradleWorkers\b/i.test(before)
      ? '$GradleWorkers = [Math]::Min($GradleWorkers, $sunnySession.Workers)\n' : '';
    const body = src.slice(start).replace(/'--max-workers=2'|(?<=\s)--max-workers=2(?=\s)/g,
      '"--max-workers=$($sunnySession.Workers)"');
    put(file, before + ". (Join-Path $PSScriptRoot 'android-optimizer.ps1')\n" +
      '$sunnySession = Start-SunnyAndroidSession\ntry {\n' + cap + body +
      '\n} finally {\n    Stop-SunnyAndroidSession $sunnySession\n}\n');
  }
  if (!preview) for (const [name,{old,value}] of changes) {
    if ((exists(name) ? read(name) : null) !== old) throw Error('Concurrent change: '+name);
    fs.mkdirSync(path.dirname(at(name)),{recursive:true});
    fs.writeFileSync(at(name),value,{flag:old===null?'wx':'w'});
    if (read(name)!==value) throw Error('Incomplete write: '+name);
  }
  return [...changes.keys()];
}
module.exports = wire;
if (require.main === module) {
  const [dir,flag,...rest] = process.argv.slice(2);
  if (!dir || (flag && flag!=='--preview') || rest.length) throw Error('Expected APP_DIR [--preview]');
  console.log(wire(dir,!!flag));
}
