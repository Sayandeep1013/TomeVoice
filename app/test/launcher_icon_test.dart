// Every theme has a launcher icon of its own (tools/brand/make_theme_icons.py)
// under the key lib/launcher_icon.dart asks Android for.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/launcher_icon.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  const res = 'android_overlay/app/src/main/res';

  test('every theme in every brightness it has has an icon', () {
    final missing = <String>[];
    for (final p in Palette.all) {
      for (final b in Brightness.values) {
        if (p.only != null && p.only != b) continue;
        final key = LauncherIcon.keyFor(p, b)!;
        for (final f in ['$res/mipmap-anydpi-v26/ic_launcher_t_$key.xml', '$res/drawable/ic_fg_t_$key.xml']) {
          if (!File(f).existsSync()) missing.add(f);
        }
      }
    }
    expect(missing, isEmpty, reason: 'run python tools/brand/make_theme_icons.py');
  });

  test('a theme with both brightnesses has a day and a night icon, a one-brightness theme one', () {
    expect(LauncherIcon.keyFor(Palette.paper, Brightness.light), 'paper_day');
    expect(LauncherIcon.keyFor(Palette.paper, Brightness.dark), 'paper_night');
    expect(LauncherIcon.keyFor(Palette.marble, Brightness.dark), 'scene_marble');
    expect(LauncherIcon.keyFor(Palette.topo, Brightness.dark), 'scene_topo_night');
  });

  test('the icon changes once the app is out of sight, never while it shows', () {
    // Turning off the entry that started TomeVoice's task closes the task a
    // moment later, DONT_KILL_APP or not. On the leave hint (2.13.0 and
    // before) Back alone never changed it, and a quick look away and back
    // closed the window. These are what keep that from coming back; a phone
    // checks the rest (docs/07 §7.9).
    const dir = 'android_overlay/app/src/main/kotlin/app/tomevoice/tomevoice_spike';
    final activity = File('$dir/MainActivity.kt').readAsStringSync();
    final icon = File('$dir/LauncherIcon.kt').readAsStringSync();
    String body(String source, String signature) {
      final start = source.indexOf(signature);
      if (start < 0) fail('$signature not found');
      var depth = 0;
      for (var i = source.indexOf('{', start); i < source.length; i++) {
        if (source[i] == '{') depth++;
        if (source[i] == '}' && --depth == 0) return source.substring(start, i + 1);
      }
      fail('$signature has no end');
    }

    // The leave hint changes nothing: Back gives none, and it comes while the window shows.
    expect(activity, isNot(contains('override fun onUserLeaveHint')));
    // Stopped (Home, Recents, Back out of the library alike): it may change,
    // not for a moment's stop nor under a picker or a permission dialog.
    final stop = body(activity, 'override fun onStop()');
    expect(stop, contains('LauncherIcon.outOfSight('));
    expect(stop, contains('!isChangingConfigurations'));
    expect(stop, contains('!startingOwn'));
    expect(stop, contains('!somethingElseOnTop()'));
    // Back in sight before it changed: put off.
    expect(body(activity, 'override fun onStart()'), contains('LauncherIcon.inSight()'));
    expect(body(icon, 'fun inSight()'), contains('removeCallbacks(later)'));
    // A little while out of sight, and only then; never with the screen off or locked.
    expect(body(icon, 'private fun settle()'), contains('postDelayed(later, SETTLE_MS)'));
    final wait = RegExp(r'SETTLE_MS = (\d+)L').firstMatch(icon);
    expect(int.parse(wait![1]!), inInclusiveRange(1000, 10000));
    expect(body(icon, 'private val later = Runnable'), contains('shown == 0 && away && seen(context)'));
    expect(body(icon, 'fun outOfSight('), contains('seen(context)'));
    expect(icon, contains('isInteractive'));
    expect(icon, contains('isKeyguardLocked'));
    // Nothing else in the app switches it at once, while a window may show.
    expect(activity, isNot(contains('LauncherIcon.apply(')));
    expect(icon, contains('private fun switchNow('));
    // The process and the reading go on through it; the new entry first.
    final apply = body(icon, 'private fun switchNow(');
    expect('setComponentEnabledSetting('.allMatches(apply).length, 2);
    expect('PackageManager.DONT_KILL_APP'.allMatches(apply).length, 2);
    expect(apply.indexOf('COMPONENT_ENABLED_STATE_ENABLED'), lessThan(apply.indexOf('COMPONENT_ENABLED_STATE_DISABLED')));
  });

  test('the two layers every icon is tinted from are there', () {
    for (final f in ['ic_launcher_page.png', 'ic_launcher_spine.png']) {
      expect(File('$res/drawable-xxxhdpi/$f').existsSync(), isTrue, reason: f);
    }
  });
}
