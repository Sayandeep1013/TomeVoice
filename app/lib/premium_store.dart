import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'prefs.dart';
import 'safe_file.dart';
import 'store_build.dart';

/// The day Premium began to be sold, as "2027-01-31": in the Play build only
/// (the GitHub build never sells it). Empty would mean nothing is locked and
/// nothing is sold.
///
/// Whoever installed TomeVoice before this day keeps every Premium feature
/// (see [Premium.early]). Set to 16 December 2026, the day of 2.18.0 and of
/// the product in the Play Console: the owner wanted it sold as soon as
/// possible (ADR-037).
const premiumFrom = '2026-12-16';

/// The one-time product's id in the Play Console. Play never lets an id be
/// changed or used again.
const premiumProduct = 'premium';

/// The Play test app (CI's variant=play-test): Premium is for sale there, so
/// the locks can be tried, and the Premium screen can pretend it was bought
/// (Play sells nothing to app.tomevoice.test).
const premiumLab = playBuild && testBuild;

/// What Play says of the purchase.
enum PurchaseState { none, pending, owned }

/// How the reader finished with Play's sheet.
enum PurchaseEnd { owned, pending, cancelled, failed }

/// Google Play Billing, as the app sees it (Billing.kt): a seam for tests.
abstract class BillingBackend {
  /// Null when Play cannot say: offline, no Play Store, the GitHub build.
  Future<PurchaseState?> state();

  /// The price as Play shows it here ("₹499.00"); null when it cannot say.
  Future<String?> price();

  /// Open Play's sheet; false when it could not be.
  Future<bool> buy();

  /// How each visit to Play's sheet ended, and a pending purchase paid later.
  Stream<PurchaseEnd> get ends;

  /// When this copy of the app was first installed: updates keep it, from
  /// GitHub's build to Play's as well (one signing key).
  Future<DateTime?> firstInstalled();
}

class ChannelBilling implements BillingBackend {
  ChannelBilling() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'purchase') return null;
      final state = (call.arguments as Map?)?['state'];
      _ends.add(PurchaseEnd.values.asNameMap()[state] ?? PurchaseEnd.failed);
      return null;
    });
  }

  static const _channel = MethodChannel('tomevoice/billing');
  static const _patience = Duration(seconds: 15);

  final _ends = StreamController<PurchaseEnd>.broadcast();

  @override
  Stream<PurchaseEnd> get ends => _ends.stream;

  Future<T?> _ask<T>(String method) async {
    try {
      return await _channel.invokeMethod<T>(method, {'product': premiumProduct}).timeout(_patience);
    } on Object {
      return null;
    }
  }

  @override
  Future<PurchaseState?> state() async => PurchaseState.values.asNameMap()[await _ask<String>('state')];

  @override
  Future<String?> price() async => (await _ask<Map<Object?, Object?>>('offer'))?['price'] as String?;

  @override
  Future<bool> buy() async => await _ask<bool>('buy') ?? false;

  @override
  Future<DateTime?> firstInstalled() async {
    final ms = await _ask<int>('firstInstalled');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }
}

/// Whether this reader has Premium, and how: bought through Google Play, or
/// kept because they were here before it was sold.
///
/// The GitHub build never sells it ([sold] is a constant false there) and has
/// everything. In the Play build what Play said last is kept (premium.json),
/// so a reader with no signal keeps what they bought; it is let go only once
/// Play has said "not yours" at two separate starts, since a new phone can be
/// a little behind.
class Premium extends ChangeNotifier {
  Premium({BillingBackend? backend, DateTime? from, bool? sold, DateTime Function()? clock})
      : _backendGiven = backend,
        from = from ?? DateTime.tryParse(premiumFrom),
        sold = sold ?? (premiumLab || (playBuild && premiumFrom != '')),
        _clock = clock ?? DateTime.now;

  static Premium? _instance;

  /// The app's one.
  static Premium get instance => _instance ??= Premium();

  @visibleForTesting
  static set instanceForTests(Premium? p) => _instance = p;

  final BillingBackend? _backendGiven;
  late final BillingBackend backend = _backendGiven ?? ChannelBilling();
  final DateTime? from;
  final DateTime Function() _clock;

  /// Premium is for sale in this build, so what it holds can be locked.
  final bool sold;

  static const fileName = 'premium.json';

  /// A "no" from Play this many starts running ends what was bought.
  static const noesToEnd = 2;

  File? _file;
  StreamSubscription<PurchaseEnd>? _ends;
  bool _bought = false;
  bool _early = false;
  bool _pending = false;
  int _noes = 0;
  bool _saidNoNow = false;
  DateTime? _since;
  String? _price;
  final _ready = Completer<void>();

  /// What is kept has been read: before that nothing is locked, so a theme
  /// that was bought never flashes to another as the app opens.
  bool get loaded => _ready.isCompleted;
  Future<void> get ready => sold ? _ready.future : Future<void>.value();

  /// Bought through Google Play: every feature, and no ads.
  bool get bought => sold && _bought;

  /// Here before Premium was sold: every feature, kept for good (ads show).
  bool get early => sold && _early;

  /// Paid for but not yet through (cash at a shop, a slow bank).
  bool get pending => sold && _pending && !_bought;

  /// What Premium holds is open to this reader.
  bool get owned => !sold || !loaded || _bought || _early;

  /// The price as Play last said it.
  String? get price => _price;

  /// Whole days since this reader first opened a version with Premium in it:
  /// ads start gently by it (ads/ad_policy.dart).
  int get daysIn {
    final s = _since;
    return s == null ? 0 : _clock().difference(s).inDays;
  }

  /// Read what is kept in [root] (the library's folder). Quick: Play is
  /// asked by [refresh], once there is a screen. In the Play build the first
  /// day is kept even while Premium is not sold, for the ads' first days.
  Future<void> load(String root) async {
    if (!sold && !playBuild) return;
    if (loaded) return;
    final file = _file = File('$root/$fileName');
    try {
      final j = jsonDecode(await file.readAsString()) as Map;
      _bought = j['bought'] == true;
      _early = j['early'] == true;
      _noes = j['noes'] as int? ?? 0;
      _since = DateTime.tryParse(j['since'] as String? ?? '');
    } on Object {
      // The first start, or a file that cannot be read: Play is asked below.
    }
    final learnt = await _learnEarly();
    if (_since == null || learnt) {
      _since ??= _clock();
      await _save();
    }
    if (!loaded) _ready.complete();
    _changed();
  }

  /// Whether the app was here before Premium was sold; kept once known, as
  /// Android cannot be asked while no screen is up (a check in the
  /// background). True when it was just found out.
  Future<bool> _learnEarly() async {
    final day = from;
    if (!sold || _early || day == null) return false;
    final installed = await backend.firstInstalled();
    return _early = installed != null && installed.isBefore(day);
  }

  /// Ask Play again: as the app opens or comes back, and for Restore.
  /// Whether Play could say.
  Future<bool> refresh() async {
    if (!sold) return false;
    await ready;
    _ends ??= backend.ends.listen(_ended);
    if (await _learnEarly()) {
      await _save();
      _changed();
    }
    final said = await backend.state();
    if (said == null) return false;
    // Play sells the test app nothing: what it pretends is left alone.
    if (premiumLab && _backendGiven == null && said == PurchaseState.none) return true;
    await _take(said);
    return true;
  }

  Future<void> _take(PurchaseState said) async {
    final was = (_bought, _pending, _noes);
    _pending = said == PurchaseState.pending;
    if (said == PurchaseState.owned) {
      _bought = true;
      _noes = 0;
    } else if (_bought && !_saidNoNow) {
      // Once a start, however often it is asked.
      _saidNoNow = true;
      if (++_noes >= noesToEnd) {
        _bought = false;
        _noes = 0;
      }
    }
    if (was == (_bought, _pending, _noes)) return;
    // Opened (or shut) at once, then kept.
    _changed();
    await _save();
  }

  Future<void> _ended(PurchaseEnd end) async {
    if (end == PurchaseEnd.owned) await _take(PurchaseState.owned);
    if (end == PurchaseEnd.pending) await _take(PurchaseState.pending);
  }

  /// The price from Play, for the screen that asks for it.
  Future<void> loadPrice() async {
    if (!sold) return;
    final p = await backend.price();
    if (p == null || p == _price) return;
    _price = p;
    notifyListeners();
  }

  /// Buy it: Play's sheet, and how the reader finished with it.
  Future<PurchaseEnd> buy() async {
    if (!sold) return PurchaseEnd.failed;
    final end = backend.ends.first..ignore();
    if (!await backend.buy()) return PurchaseEnd.failed;
    final how = await end;
    await _ended(how);
    await _saving;
    return how;
  }

  /// The test app only: as though Play had said so, or ([early]) as though
  /// the reader had been here before Premium was sold.
  Future<void> pretend(PurchaseState state, {bool early = false}) async {
    if (!premiumLab) return;
    _early = early;
    _noes = noesToEnd - 1;
    _saidNoNow = false;
    await _take(state);
    await _save();
    _changed();
  }

  /// One write after another: a purchase is told twice, by Play's sheet and
  /// to whoever opened it.
  Future<void> _saving = Future<void>.value();
  Future<void> _save() => _saving = _saving.then((_) => _write());

  Future<void> _write() async {
    final file = _file;
    if (file == null) return;
    try {
      await writeSafely(
        file,
        jsonEncode({
          'bought': _bought,
          if (_early) 'early': true,
          if (_noes > 0) 'noes': _noes,
          if (_since case final s?) 'since': s.toIso8601String(),
        }),
      );
    } on FileSystemException {
      // Play is asked again at the next start.
    }
  }

  void _changed() {
    notifyListeners();
    // The theme may be one Premium holds: the app is drawn again.
    ListeningPrefs.revision.value++;
  }

  @override
  void dispose() {
    unawaited(_ends?.cancel());
    super.dispose();
  }
}
