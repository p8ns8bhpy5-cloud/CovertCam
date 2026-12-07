/*
 * CovertCam — 音量键处理方法 frida 探测脚本（iOS 17.0 / SpringBoard）
 *
 * 目的：在不假设私有 selector 一定存在的前提下，先枚举 SpringBoard 进程内
 *       与硬件音量键相关的类与方法，真机按音量键时观察哪个方法被调用，
 *       再把命中的 selector 回填到 AxsCovertCamController.m 的候选表。
 *
 * 用法（设备已越狱、装了 frida）：
 *   枚举模式（先跑这个，只列类与方法，不挂 hook）：
 *     frida -U -n SpringBoard -l volume_probe.js
 *
 *   Hook 模式：把 ENUM_ONLY 改为 false，对候选方法挂拦截，按键时打印调用。
 *
 * 安全边界：只按关键词匹配类名/方法名；脚本只读取与打印，不修改任何行为。
 */

'use strict';

// true = 只枚举；false = 枚举后继续挂候选 hook。
var ENUM_ONLY = true;

var CLASS_KEYWORDS = [
  'volume', 'button', 'hardware', 'keyevent', 'hardwarebutton',
  'buttonaction', 'powerbutton', 'sbuicontroller', 'mediaservice'
];

var METHOD_KEYWORDS = [
  'volume', 'button', 'press', 'release', 'up', 'down', 'handle',
  'hardware', 'key', 'event'
];

// 已知常见候选（不同版本存在性以真机枚举为准）。
var KNOWN_CLASSES = [
  'SpringBoard',
  'SBUIController',
  'SBVolumeControl',
  'SBHardwareButtonManager',
  'SBMainWorkspace'
];

function log() {
  var args = Array.prototype.slice.call(arguments);
  console.log.apply(console, ['[volume-probe]'].concat(args));
}

function lower(s) { return String(s).toLowerCase(); }

function matchesAny(text, keywords) {
  var t = lower(text);
  for (var i = 0; i < keywords.length; i++) {
    if (t.indexOf(keywords[i]) !== -1) return true;
  }
  return false;
}

function enumerateClasses() {
  log('===== 阶段 A：枚举音量/按键相关类 =====');
  var all = Object.keys(ObjC.classes);
  var hit = [];
  for (var i = 0; i < all.length; i++) {
    if (matchesAny(all[i], CLASS_KEYWORDS)) hit.push(all[i]);
  }
  hit.sort();
  log('命中类 ' + hit.length + ' 个：');
  hit.forEach(function (name) {
    var cls = ObjC.classes[name];
    var methods = [];
    try { methods = cls.$ownMethods; } catch (e) {}
    var cand = methods.filter(function (m) {
      return matchesAny(m, METHOD_KEYWORDS);
    });
    log('  • ' + name + '  (ownMethods=' + methods.length + ', 候选 ' + cand.length + ')');
    cand.slice(0, 40).forEach(function (m) { log('      - ' + m); });
  });

  log('');
  log('===== 已知类存在性核对 =====');
  KNOWN_CLASSES.forEach(function (name) {
    log('  ' + (ObjC.classes[name] ? '[OK] ' : '[MISS] ') + name);
  });
}

function hookClassMethods(clsName) {
  var cls = ObjC.classes[clsName];
  if (!cls) return;
  var methods = [];
  try { methods = cls.$ownMethods; } catch (e) { return; }

  methods.forEach(function (sel) {
    if (!matchesAny(sel, METHOD_KEYWORDS)) return;
    var target = cls[sel];
    if (!target) return;
    try {
      var origImpl = target.implementation;
      target.implementation = function () {
        log('命中 -[' + clsName + ' ' + sel + ']  args=' + arguments.length);
        return origImpl.apply(this, arguments);
      };
    } catch (e) {
      log('  hook 失败 ' + clsName + ' -[' + sel + ']: ' + e.message);
    }
  });
}

function enumerateInstancesAndHook() {
  log('');
  log('===== 阶段 B：已知类候选 hook =====');
  KNOWN_CLASSES.forEach(function (name) {
    if (ObjC.classes[name]) hookClassMethods(name);
  });
}

Java.perform ? Java.perform(main) : main();

function main() {
  setTimeout(function () {
    enumerateClasses();
    if (!ENUM_ONLY) enumerateInstancesAndHook();
    log('完成。ENUM_ONLY=' + ENUM_ONLY);
  }, 500);
}
