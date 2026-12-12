// The memory graph's "Everyone": the whole cast round a wheel. Each one is a
// spoke, and the spoke is the book itself, its start by the hub and now at
// the rim, lit where they appear: those always there are solid beams, those
// long gone go dark towards the rim. Groups wear an arc, and the ties run
// across the middle. Picking someone turns the wheel to bring them to the
// top, opens room round those tied to them, and draws their ties out.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';

import '../../theme.dart';
import 'graph_screen.dart' show GraphNames, GraphPainter, linkColour;
import 'ledger.dart';
import 'whos_who_screen.dart' show kindColour, kindLabel;

const _tau = math.pi * 2;

/// [a] brought within half a turn either way of nothing.
double _wrap(double a) => a - _tau * ((a + math.pi) / _tau).floorToDouble();

double _mix(double a, double b, double t) => a + (b - a) * t;

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

/// A tie across the wheel, between two places on it.
typedef RingTie = ({int a, int b, LinkKind kind, int weight, int fromCh});

/// A group's stretch of the wheel: its first and last place, its colour,
/// its name for the chip, and the group (or, by kind, the kind's order).
typedef RingArc = ({int from, int to, Color colour, int group, String label});

/// Who sits where round the wheel, and in what colour.
class RingModel {
  RingModel._(this.nodes, this.group, this.colour, this.rank, this.arcs, this.most, List<GraphEdge> edges)
      : place = {for (final (i, n) in nodes.indexed) n.id: i} {
    // Once, for every chapter: what was said of two first, in the order it
    // was, then the scenes they share, the most first.
    final shared = <(GraphEdge, int, int)>[];
    for (final e in edges) {
      final a = place[e.a], b = place[e.b];
      if (a == null || b == null || a == b) continue;
      (e.kind == LinkKind.shared ? shared : _ties).add((e, a, b));
    }
    shared.sort((x, y) => y.$1.weight.compareTo(x.$1.weight));
    _ties.addAll(shared);
  }

  factory RingModel(
    GraphData data, {
    required Map<int, int> cluster,
    required bool byGroup,
    required Color plain,
    bool hideEarlier = false,
  }) {
    final all = [
      for (final n in data.nodes)
        if (!(hideEarlier && (n.firstCh ?? 0) < 0)) n,
    ];
    final kinds = {for (final n in all) n.kind}.toList()..sort();
    int keyOf(GraphNode n) => byGroup ? (cluster[n.id] ?? -1) : kinds.indexOf(n.kind);
    final by = <int, List<GraphNode>>{};
    for (final n in all) {
      (by[keyOf(n)] ??= []).add(n);
    }
    // One or two alone make no group of their own (kinds always do).
    final loose = <GraphNode>[];
    final groups = <(int, List<GraphNode>)>[];
    for (final MapEntry(:key, :value) in by.entries) {
      if (key < 0 || (byGroup && value.length < 3)) {
        loose.addAll(value);
      } else {
        groups.add((key, value));
      }
    }
    groups.sort((a, b) {
      final c = b.$2.length.compareTo(a.$2.length);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    // Groups most tied to each other side by side, so fewer ties cross.
    final at = <int, int>{
      for (final (i, g) in groups.indexed)
        for (final n in g.$2) n.id: i,
    };
    final tied = List.generate(groups.length, (_) => List<double>.filled(groups.length, 0));
    for (final e in data.edges) {
      final a = at[e.a], b = at[e.b];
      if (a == null || b == null || a == b) continue;
      final w = e.kind == LinkKind.shared ? math.min(e.weight, 12) / 4 : 3.0;
      tied[a][b] += w;
      tied[b][a] += w;
    }
    final order = <int>[];
    final left = {for (var i = 0; i < groups.length; i++) i};
    var now = 0;
    while (left.isNotEmpty) {
      order.add(now);
      left.remove(now);
      var best = -1;
      var most = -1.0;
      for (final j in left) {
        final v = tied[now][j] / math.sqrt(groups[j].$2.length);
        if (v > most) {
          most = v;
          best = j;
        }
      }
      now = best;
    }
    // In a group, the best known in the middle of its arc.
    List<GraphNode> hill(List<GraphNode> g) {
      final s = [...g]..sort((a, b) {
          final c = b.weight.compareTo(a.weight);
          return c != 0 ? c : a.id.compareTo(b.id);
        });
      final before = <GraphNode>[], after = <GraphNode>[];
      for (final (i, n) in s.indexed) {
        (i.isOdd ? before : after).add(n);
      }
      return [...before.reversed, ...after];
    }

    final nodes = <GraphNode>[];
    final group = <int>[];
    final colour = <Color>[];
    final arcs = <RingArc>[];
    void add(int key, List<GraphNode> members, Color c, String label) {
      if (members.isEmpty) return;
      final from = nodes.length;
      for (final n in hill(members)) {
        nodes.add(n);
        group.add(key);
        colour.add(c);
      }
      arcs.add((from: from, to: nodes.length - 1, colour: c, group: key, label: label));
    }

    for (final i in order) {
      final (key, members) = groups[i];
      final top = members.reduce((a, b) => b.weight > a.weight ? b : a);
      add(
        key,
        members,
        byGroup ? GraphPainter.groupColour(key) : kindColour(members.first.kind),
        byGroup ? '${top.name} and ${members.length - 1} more' : kindLabel(members.first.kind),
      );
    }
    add(-1, loose, plain, 'The rest');

    final heaviest = [for (var i = 0; i < nodes.length; i++) i]..sort((a, b) {
        final c = nodes[b].weight.compareTo(nodes[a].weight);
        return c != 0 ? c : a.compareTo(b);
      });
    final rank = List<int>.filled(nodes.length, 0);
    for (final (r, i) in heaviest.indexed) {
      rank[i] = r;
    }
    final most = [
      for (final n in nodes) n.presence.isEmpty ? 1 : math.max(1, n.presence.reduce(math.max)),
    ];
    return RingModel._(nodes, group, colour, rank, arcs, most, data.edges);
  }

  final List<GraphNode> nodes;
  final List<(GraphEdge, int, int)> _ties = [];

  /// Each one's group (-1: in none).
  final List<int> group;
  final List<Color> colour;

  /// Each one's standing by how many chapters they are in, 0 the most.
  final List<int> rank;
  final List<RingArc> arcs;

  /// The most chapters each is in, in any one stretch of the book.
  final List<int> most;

  /// Where on the wheel each one sits, by id.
  final Map<int, int> place;

  int get length => nodes.length;

  /// How big the point at each one's rim is.
  double radius(int i) => 1.5 + 4.2 * math.exp(-rank[i] / 7);

  /// The ties that hold at [chapter], one a pair: the latest said relation,
  /// or the scenes the two share. The strongest first.
  List<RingTie> tiesAt(int chapter, Set<LinkKind> hidden) {
    final by = <(int, int), RingTie>{};
    for (final (e, a, b) in _ties) {
      if (hidden.contains(e.kind) || !e.at(chapter)) continue;
      final key = a < b ? (a, b) : (b, a);
      final had = by[key];
      if (had != null && e.kind == LinkKind.shared) continue;
      by[key] = (
        a: a,
        b: b,
        kind: e.kind,
        weight: e.weight,
        fromCh: had == null ? e.fromCh : math.min(had.fromCh, e.fromCh),
      );
    }
    return by.values.toList();
  }

  /// Where each one sits, as angles clockwise from the top: an even share
  /// each, or, with some [lit], more room for them (most for the [picked]).
  ({Float64List mid, Float64List wide}) angles({Map<int, double> lit = const {}, int? picked}) {
    final n = length;
    final mid = Float64List(n), wide = Float64List(n);
    if (n == 0) return (mid: mid, wide: wide);
    final full = lit.values.where((v) => v >= 1).length;
    final roomy = math.min(5.0, 1 + n * 0.3 / math.max(4, full));
    var total = 0.0;
    for (var i = 0; i < n; i++) {
      final l = lit[i];
      final double w;
      if (lit.isEmpty) {
        w = 1;
      } else if (i == picked) {
        w = n * 0.05 + 3;
      } else {
        w = l == null ? 0.6 : (l >= 1 ? roomy : 0.8);
      }
      wide[i] = w;
      total += w;
    }
    final gap = arcs.length < 2 ? 0.0 : math.min(0.045, 0.9 / arcs.length);
    final unit = (_tau - gap * arcs.length) / total;
    final ends = {for (final a in arcs) a.to};
    var at = gap / 2;
    for (var i = 0; i < n; i++) {
      wide[i] *= unit;
      mid[i] = at + wide[i] / 2;
      at += wide[i] + (ends.contains(i) ? gap : 0);
    }
    return (mid: mid, wide: wide);
  }
}

/// The whole cast round a wheel (see the top of this file).
class GraphRing extends StatefulWidget {
  const GraphRing({
    super.key,
    required this.data,
    required this.cluster,
    required this.byGroup,
    required this.chapter,
    this.told,
    required this.end,
    required this.playing,
    required this.picked,
    this.second,
    this.path,
    this.hiddenLinks = const {},
    this.hideEarlier = false,
    this.names = GraphNames.key,
    this.groupNames = const {},
    this.aside,
    required this.ink,
    required this.ground,
    required this.dark,
    required this.onPick,
  });

  final GraphData data;
  final Map<int, int> cluster;
  final bool byGroup;

  /// The chapter it is shown at, and the last that may be shown.
  final int chapter;
  final int end;

  /// The chapter it is to move to, told without its being built again.
  final ValueListenable<int>? told;

  /// Whether the story is being played (the chapters sweep outwards).
  final bool playing;
  final int? picked;
  final int? second;

  /// The chain of ties between the two picked, by id.
  final List<int>? path;
  final Set<LinkKind> hiddenLinks;
  final bool hideEarlier;
  final GraphNames names;
  final Map<int, String> groupNames;

  /// On a low, wide screen, the room kept at the wheel's right (and how much
  /// of its foot is taken): its groups stand there, not under it.
  final ({double wide, double foot})? aside;

  final Color ink;
  final Color ground;
  final bool dark;
  final ValueChanged<int?> onPick;

  @override
  State<GraphRing> createState() => GraphRingState();
}

class GraphRingState extends State<GraphRing> with TickerProviderStateMixin {
  final RingScene scene = RingScene();

  /// The wheel coming in: its arcs sweep round, the spokes light outwards,
  /// then the ties.
  late final AnimationController _enter =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  /// From one pick to the next: the turn, the room, the light.
  late final AnimationController _focus =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 720), value: 1);

  /// The light that runs along the ties of the one picked: three times, then
  /// still.
  late final AnimationController _run =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 6000));

  /// The chapter the rim of light is at, following [GraphRing.chapter].
  late final AnimationController _wave = AnimationController.unbounded(vsync: this);

  /// The wheel let go of mid-turn, slowing to rest.
  late final AnimationController _coast = AnimationController.unbounded(vsync: this);
  double _coasted = 0;

  /// Back to all of it, from closer.
  late final AnimationController _zoom =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 380), value: 1);

  /// The wheel eased to the room it has, as that changes (a panel opened
  /// under it, the sliders gone).
  late final AnimationController _room =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 520), value: 1);
  double _wide = 0;
  double _zoomFrom = 1, _zoomTo = 1;
  Offset _panFrom = Offset.zero, _panTo = Offset.zero;

  /// The chapter it stands at: [GraphRing.chapter], or the last one told.
  late int _chapter = widget.chapter;

  /// The group lit, by its chip.
  int? _group;
  bool _began = false;

  bool get _still => MediaQuery.of(context).disableAnimations;

  @override
  void initState() {
    super.initState();
    widget.told?.addListener(_tell);
    _enter.addStatusListener(_settled);
    _focus.addStatusListener(_settled);
    _coast.addStatusListener(_settled);
    _coast.addListener(() {
      scene.turnBy(_coast.value - _coasted);
      _coasted = _coast.value;
    });
    _zoom.addListener(() {
      final t = Curves.easeOutCubic.transform(_zoom.value);
      scene
        ..zoom = _mix(_zoomFrom, _zoomTo, t)
        ..pan = Offset.lerp(_panFrom, _panTo, t)!;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_began) return;
    _began = true;
    _wave.value = _waveAt(widget.chapter);
    _rebuild();
    _come(const Duration(milliseconds: 1500));
    if (widget.picked != null) _light();
  }

  void _tell() => _moveTo(widget.told!.value);

  void _moveTo(int chapter) {
    if (chapter == _chapter) return;
    _chapter = chapter;
    scene.ties = scene.model.tiesAt(chapter, widget.hiddenLinks);
    _sweep();
    // Those lit stay so, with their ties as they now are.
    if (widget.picked != null || _group != null) _light(now: true);
  }

  @override
  void didUpdateWidget(GraphRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.told != widget.told) {
      oldWidget.told?.removeListener(_tell);
      widget.told?.addListener(_tell);
    }
    final fresh = oldWidget.data != widget.data ||
        oldWidget.cluster != widget.cluster ||
        oldWidget.byGroup != widget.byGroup ||
        oldWidget.hideEarlier != widget.hideEarlier;
    if (fresh) {
      _group = null;
      _chapter = widget.chapter;
      _rebuild();
      _wave.value = _waveAt(widget.chapter);
      _come(const Duration(milliseconds: 1000));
      _light(now: true);
      return;
    }
    final tiesMoved = _chapter != widget.chapter || !_sameSet(oldWidget.hiddenLinks, widget.hiddenLinks);
    if (tiesMoved) scene.ties = scene.model.tiesAt(widget.chapter, widget.hiddenLinks);
    if (_chapter != widget.chapter) {
      _chapter = widget.chapter;
      _sweep();
    }
    if (oldWidget.picked != widget.picked || oldWidget.second != widget.second || oldWidget.path != widget.path) {
      if (widget.picked != null) _group = null;
      _light();
    } else if (tiesMoved && (widget.picked != null || _group != null)) {
      // The same one, at another chapter: their ties as they now are, not
      // drawn out afresh.
      _light(now: true);
    }
  }

  static bool _sameSet(Set<LinkKind> a, Set<LinkKind> b) => a.length == b.length && a.containsAll(b);

  @override
  void dispose() {
    widget.told?.removeListener(_tell);
    _enter.dispose();
    _focus.dispose();
    _run.dispose();
    _wave.dispose();
    _coast.dispose();
    _zoom.dispose();
    _room.dispose();
    scene.dispose();
    super.dispose();
  }

  /// At rest: the names can be found by a screen reader where they now are.
  void _settled(AnimationStatus s) {
    if (s != AnimationStatus.completed || !mounted) return;
    scene.turning = false;
    setState(() {});
  }

  /// Where the light's rim is for [chapter]: past the end, for all of it.
  double _waveAt(int chapter) => chapter >= widget.end ? widget.end + 1 + (widget.end + 1) * 0.04 : chapter.toDouble();

  void _sweep() {
    final to = _waveAt(_chapter);
    if (_still) {
      _wave.value = to;
    } else if (widget.playing) {
      // The story played moves on every eighth of a second: straight on from
      // one to the next, so the rim runs out evenly.
      _wave.animateTo(to, duration: const Duration(milliseconds: 150));
    } else {
      _wave.animateTo(to, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  void _rebuild() {
    scene
      ..model = RingModel(
        widget.data,
        cluster: widget.cluster,
        byGroup: widget.byGroup,
        plain: Color.lerp(widget.ink, const Color(0xFF8C8C96), 0.5)!,
        hideEarlier: widget.hideEarlier,
      )
      ..ties = scene.model.tiesAt(widget.chapter, widget.hiddenLinks)
      ..start();
  }

  void _come(Duration over) {
    if (_still) {
      _enter.value = 1;
      return;
    }
    _enter
      ..duration = over
      ..forward(from: 0);
  }

  /// The room there now is: the wheel goes to it from the size it stands at
  /// (at once the first time, and when the phone is turned).
  void _fitTo(Size box) {
    if (box.height == scene.highTo && box.width == _wide) return;
    final first = _still || box.width != _wide;
    final now = scene.high(_room.value);
    _wide = box.width;
    scene
      ..highFrom = first ? box.height : now
      ..highTo = box.height;
    if (first) {
      _room.value = 1;
    } else {
      _room.forward(from: 0);
    }
  }

  /// Lights what is picked now (someone, two and what joins them, a group,
  /// or nothing), from however the wheel stands.
  void _light({bool now = false}) {
    _coast.stop();
    scene.turning = false;
    scene.light(
      focusT: Curves.easeOutCubic.transform(_focus.value),
      picked: widget.picked,
      second: widget.second,
      path: widget.path,
      group: _group,
    );
    if (_zoomTo != 1 || _panTo != Offset.zero) _zoomBack();
    if (_still || now) {
      _focus.value = 1;
      _run.value = 1;
      return;
    }
    _focus.forward(from: 0);
    if (widget.picked != null) {
      _run.forward(from: 0);
    } else {
      _run.value = 1;
    }
  }

  void _zoomTowards(double zoom, Offset pan) {
    _zoomFrom = scene.zoom;
    _panFrom = scene.pan;
    _zoomTo = zoom;
    _panTo = pan;
    if (_still) {
      _zoom.value = 1;
      scene
        ..zoom = zoom
        ..pan = pan;
      setState(() {});
    } else {
      _zoom.forward(from: 0);
    }
  }

  void _zoomBack() => _zoomTowards(1, Offset.zero);

  /// All of it, as it started.
  void fit() => _zoomBack();

  // One finger turns the wheel; two bring it closer and move it.
  Offset _was = Offset.zero;
  double _scaleWas = 1;
  double _speed = 0;
  Duration _at = Duration.zero;
  final Stopwatch _clock = Stopwatch()..start();

  void _scaleStart(ScaleStartDetails d) {
    _coast.stop();
    _zoom.stop();
    _was = d.localFocalPoint;
    _scaleWas = 1;
    _speed = 0;
    _at = _clock.elapsed;
  }

  void _scaleUpdate(ScaleUpdateDetails d) {
    final centre = scene.centre;
    if (d.pointerCount > 1) {
      final by = d.scale / _scaleWas;
      _scaleWas = d.scale;
      final to = (scene.zoom * by).clamp(1.0, 8.0);
      final real = to / scene.zoom;
      // Round the fingers: what is under them stays under them.
      final held = _was - centre;
      scene
        ..pan += (d.localFocalPoint - _was) + held * (1 - real)
        ..zoom = to;
      if (to == 1) scene.pan = scene.pan * 0.8;
      _zoomTo = to;
      _panTo = scene.pan;
    } else {
      final a = _was - centre, b = d.localFocalPoint - centre;
      // By the very middle a small move would be half a turn.
      if (a.distance > 24 && b.distance > 24) {
        final turn = _wrap(b.direction - a.direction);
        scene
          ..turning = true
          ..turnBy(turn);
        final now = _clock.elapsed;
        final dt = (now - _at).inMicroseconds / 1e6;
        if (dt > 0) _speed = _mix(_speed, turn / dt, 0.5);
        _at = now;
      }
    }
    _was = d.localFocalPoint;
    scene.touched();
  }

  void _scaleEnd(ScaleEndDetails d) {
    final held = (_clock.elapsed - _at).inMilliseconds > 80;
    if (!_still && !held && _speed.abs() > 0.4) {
      _coasted = 0;
      _coast.animateWith(FrictionSimulation(0.12, 0, _speed.clamp(-14.0, 14.0),
          // Still once it can no longer be seen to move.
          tolerance: const Tolerance(velocity: 0.03)));
    } else {
      setState(() => scene.turning = false);
    }
    _speed = 0;
  }

  void _tap(Offset p) {
    final hit = scene.hit(p);
    if (hit == null && _group != null) {
      setState(() => _group = null);
      _light();
      return;
    }
    // Tapped again: let go.
    widget.onPick(hit == widget.picked && widget.second == null ? null : hit);
  }

  void _pickGroup(int group) {
    setState(() => _group = _group == group ? null : group);
    if (widget.picked != null) {
      widget.onPick(null); // Lit when the pick is let go of (didUpdateWidget).
    } else {
      _light();
    }
  }

  String _arcName(RingArc a) => widget.byGroup ? (widget.groupNames[a.group] ?? a.label) : a.label;

  @override
  Widget build(BuildContext context) {
    scene
      ..wave = _wave.value
      ..ink = widget.ink
      ..ground = widget.ground
      ..dark = widget.dark
      ..names = widget.names
      ..end = widget.end
      ..pixels = MediaQuery.devicePixelRatioOf(context)
      ..title = _group == null
          ? null
          : scene.model.arcs.where((a) => a.group == _group).map(_arcName).firstOrNull;
    final chips = [
      for (final a in scene.model.arcs)
        if (a.group >= 0) a,
    ]..sort((a, b) => (b.to - b.from).compareTo(a.to - a.from));
    final wheel = ClipRect(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _tap(d.localPosition),
        onScaleStart: _scaleStart,
        onScaleUpdate: _scaleUpdate,
        onScaleEnd: _scaleEnd,
        child: LayoutBuilder(
          builder: (context, box) {
            _fitTo(box.biggest);
            // On its own: what is round it is not drawn again with it.
            return RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: RingPainter(
                  scene,
                  enter: _enter,
                  focus: _focus,
                  run: _run,
                  wave: _wave,
                  room: _room,
                  playing: widget.playing,
                  onPick: widget.onPick,
                  repaint: Listenable.merge([_enter, _focus, _run, _wave, _coast, _zoom, _room, scene.touches]),
                ),
              ),
            );
          },
        ),
      ),
    );
    // The groups, the biggest first: a tap lights one and brings it up.
    final groups = [
      if (widget.picked == null && chips.length > 1)
        for (final a in chips)
          ChoiceChip(
            avatar: CircleAvatar(backgroundColor: a.colour, radius: 5),
            showCheckmark: false,
            label: Text(_arcName(a)),
            selected: _group == a.group,
            onSelected: (_) => _pickGroup(a.group),
          ),
    ];
    if (widget.aside case (:final wide, :final foot)) {
      return Row(
        children: [
          Expanded(child: wheel),
          SizedBox(
            width: wide,
            child: Padding(
              padding: EdgeInsets.only(right: Gap.s, bottom: foot),
              child: SingleChildScrollView(
                child: EasedIn(child: Wrap(spacing: Gap.s, children: groups)),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        Expanded(child: wheel),
        if (groups.isNotEmpty)
          EasedIn(
            child: SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Gap.page),
                children: [
                  for (final chip in groups) Padding(padding: const EdgeInsets.only(right: Gap.s), child: chip),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// What comes onto the screen beside the wheel: up a little and into sight,
/// moving nothing else as it does. At once with Animations off.
class EasedIn extends StatelessWidget {
  const EasedIn({super.key, this.rise = 0, required this.child});

  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, rise * (1 - t)), child: child),
        ),
        child: child,
      );
}

/// A name written on the wheel: whose, how strongly, and how large.
typedef _Name = ({int i, double alpha, bool big});

/// The wheel as it stands, and how it is drawn.
class RingScene {
  late RingModel model;
  List<RingTie> ties = const [];

  Color ink = const Color(0xFFECEEEC);
  Color ground = const Color(0xFF101614);
  bool dark = true;
  GraphNames names = GraphNames.key;
  int end = 0;
  double wave = 0;

  /// The screen's pixels to a dp.
  double pixels = 1;

  /// The lit group's name, over the wheel.
  String? title;

  double zoom = 1;
  Offset pan = Offset.zero;

  /// Told when a finger moves the wheel.
  final ValueNotifier<int> touches = ValueNotifier(0);
  void touched() => touches.value++;

  static const _amber = Color(0xFFE07A3A);

  // From how it stood to how it will stand, as the pick changes.
  late ({Float64List mid, Float64List wide}) _from, _to;
  late Float64List _lightFrom, _lightTo;
  double _turnFrom = 0, _turnTo = 0;
  double _onFrom = 0, _onTo = 0;
  double _webFrom = 0, _webTo = 0;

  int? _picked, _before;
  Map<int, double> _lit = const {};
  List<int> _path = const [];
  int? _group;

  // Where it is on the screen, as last drawn.
  Size _size = Size.zero;
  double _t = 1;
  double _rim = 100;

  /// The height the wheel is fitted to: from one, to another.
  double highFrom = 0, highTo = 0;
  double _high = 0;
  double high(double room) => _mix(highFrom, highTo, Curves.easeOutCubic.transform(room));

  /// Turned by a finger, or still coasting.
  bool turning = false;

  Offset _centreAt(double on, double high) => Offset(_size.width / 2, high / 2 + 8 * on) + pan;
  Offset get centre => _centreAt(_mix(_onFrom, _onTo, _t), _high);

  /// The wheel's size with nothing closer, to the groups' arcs.
  double _rest(double on, double high) =>
      math.max(56, math.min(_size.width / 2 - 64 - 8 * on, high / 2 - 56 - 2 * on));

  /// A new cast: nothing lit, the wheel as it starts.
  void start() {
    final n = model.length;
    _from = _to = model.angles();
    _lightFrom = Float64List(n)..fillRange(0, n, 1);
    _lightTo = Float64List(n)..fillRange(0, n, 1);
    _turnFrom = _turnTo = _onFrom = _onTo = _webFrom = _webTo = 0;
    _picked = _before = _group = null;
    _lit = const {};
    _path = const [];
    _headingWas = null;
    _shut();
  }

  void turnBy(double a) {
    _turnFrom += a;
    _turnTo += a;
  }

  /// What is to be lit, from how the wheel stands at [focusT] of the last.
  void light({required double focusT, int? picked, int? second, List<int>? path, int? group}) {
    final n = model.length;
    final t = focusT;
    final mid = Float64List(n), wide = Float64List(n), lights = Float64List(n);
    for (var i = 0; i < n; i++) {
      mid[i] = _mix(_from.mid[i], _to.mid[i], t);
      wide[i] = _mix(_from.wide[i], _to.wide[i], t);
      lights[i] = _mix(_lightFrom[i], _lightTo[i], t);
    }
    _from = (mid: mid, wide: wide);
    _lightFrom = lights;
    _turnFrom = _mix(_turnFrom, _turnTo, t);
    _onFrom = _mix(_onFrom, _onTo, t);
    _webFrom = _mix(_webFrom, _webTo, t);

    final p = picked == null ? null : model.place[picked];
    final s = second == null ? null : model.place[second];
    _before = _picked;
    _picked = p;
    _group = p == null ? group : null;
    _path = [
      for (final id in path ?? const <int>[])
        if (model.place[id] case final int i) i,
    ];
    if (_path.length < 2) _path = const [];
    final lit = <int, double>{};
    if (_path.isNotEmpty) {
      for (final i in _path) {
        lit[i] = 1;
      }
    } else if (s != null) {
      lit[s] = 1;
    } else if (p != null) {
      for (final e in ties) {
        final o = e.a == p ? e.b : (e.b == p ? e.a : null);
        if (o == null) continue;
        lit[o] = e.kind == LinkKind.shared ? math.min(0.5, 0.2 + e.weight * 0.02) : 1;
      }
    } else if (_group != null) {
      for (var i = 0; i < n; i++) {
        if (model.group[i] == _group) lit[i] = 1;
      }
    }
    if (p != null) lit[p] = 1;
    _lit = lit;
    final on = lit.isNotEmpty;
    _to = model.angles(lit: lit, picked: p);
    _lightTo = Float64List(n);
    for (var i = 0; i < n; i++) {
      final l = lit[i] ?? 0;
      _lightTo[i] = !on ? 1 : 0.14 + 0.86 * (l >= 1 ? 1 : l * 0.7);
    }
    _onTo = on ? 1 : 0;
    _webTo = p == null && _group != null ? 1 : 0;
    // The one picked, or the group's middle, round to the top, the short way.
    double? up;
    if (p != null) {
      up = _to.mid[p];
    } else if (_group != null) {
      for (final a in model.arcs) {
        if (a.group == _group) up = (_to.mid[a.from] + _to.mid[a.to]) / 2;
      }
    }
    _turnTo = up == null ? _turnFrom : _turnFrom + _wrap(-up - _turnFrom);
  }

  double _mid(int i) => _mix(_from.mid[i], _to.mid[i], _t) + _mix(_turnFrom, _turnTo, _t);
  double _wide(int i) => _mix(_from.wide[i], _to.wide[i], _t);

  bool _met(int i) => (model.nodes[i].firstCh ?? 0) <= wave;

  /// Where [id]'s point is on the screen, as last drawn (null: not shown).
  Offset? pointOf(int id) {
    final i = model.place[id];
    if (i == null || _size.isEmpty) return null;
    return centre + Offset.fromDirection(_mid(i) - math.pi / 2, _rim - 9);
  }

  /// Who is under a finger at [p]: the nearest along the wheel, the bigger
  /// first; nobody in the middle.
  int? hit(Offset p) {
    final d = p - centre;
    final r = d.distance;
    if (r < (_rim - 9) * 0.5 || model.length == 0) return null;
    final a = d.direction + math.pi / 2;
    int? best;
    var least = 24.0;
    for (var i = 0; i < model.length; i++) {
      if (!_met(i)) continue;
      final off = _wrap(a - _mid(i)).abs() * math.min(r, _rim);
      final score = off - model.radius(i) * 1.2 - (_lit[i] == 1 ? 3 : 0);
      if (off < 26 && score < least) {
        least = score;
        best = i;
      }
    }
    return best == null ? null : model.nodes[best].id;
  }

  // ---- Drawing ----

  final Map<int, _Lot> _lots = {};

  /// A straight piece from [x1],[y1] to [x2],[y2] kept to be drawn with all
  /// others of its colour, strength and width, in one go.
  void _piece(double x1, double y1, double x2, double y2, Color c, double alpha, double width) {
    final a = (alpha * 48).round();
    if (a <= 0) return;
    final w = math.max(1, (width / 0.3).round());
    final key = (c.toARGB32() & 0xFFFFFF) << 16 | (math.min(a, 48) << 8) | math.min(w, 255);
    (_lots[key] ??= _Lot()).add(x1, y1, x2, y2);
  }

  void _drawPieces(Canvas canvas, {bool light = false}) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = light && dark ? BlendMode.plus : BlendMode.srcOver;
    for (final MapEntry(:key, value: lot) in _lots.entries) {
      if (lot.n == 0) continue;
      paint
        ..color = Color(0xFF000000 | (key >> 16)).withValues(alpha: ((key >> 8) & 0xFF) / 48)
        ..strokeWidth = (key & 0xFF) * 0.3;
      canvas.drawRawPoints(ui.PointMode.lines, lot.points, paint);
      lot.n = 0;
    }
    if (_lots.length > 600) _lots.clear();
  }

  static final Map<int, ui.Shader> _glows = {};

  /// A soft round light of [c] at [p].
  void _glow(Canvas canvas, Offset p, double r, Color c, double alpha) {
    if (alpha < 0.01) return;
    if (_glows.length > 200) _glows.clear();
    final shader = _glows[c.toARGB32()] ??=
        ui.Gradient.radial(Offset.zero, 1, [c, c.withValues(alpha: c.a * 0.35), c.withValues(alpha: 0)], [0, 0.35, 1]);
    canvas
      ..save()
      ..translate(p.dx, p.dy)
      ..scale(r)
      ..drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = shader
          ..color = Colors.white.withValues(alpha: _clamp01(alpha))
          ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver,
      )
      ..restore();
  }

  static final _text = <(String, int, int, double, int, bool), TextPainter>{};

  static TextPainter _words(String s, double size, FontWeight w, Color c, double room, {bool halo = false}) {
    final wide = (room / 8).floor();
    return _text[(s, wide, c.toARGB32(), size, w.value, halo)] ??= TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: 'Figtree',
          fontSize: size,
          fontWeight: w,
          color: halo ? null : c,
          foreground: halo
              ? (Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = size * 0.3
                ..strokeJoin = StrokeJoin.round
                ..color = c)
              : null,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: math.max(24.0, wide * 8.0));
  }

  static void _dropWords() {
    if (_text.length < 1600) return;
    for (final t in _text.values) {
      t.dispose();
    }
    _text.clear();
  }

  // Kept as pictures while they stay the same: the wheel itself, which a
  // finger only turns round, and the names, which must stay upright.
  final _body = _Kept(), _labels = _Kept();

  // The ties that have grown whole, kept while the story plays on from
  // chapter to chapter, and those still growing.
  ui.Picture? _whole;
  Object? _wholeFor;
  final List<RingTie> _growing = [];

  void _shut() {
    _whole?.dispose();
    _whole = null;
    _wholeFor = null;
    _body.drop();
    _labels.drop();
  }

  void dispose() {
    _shut();
    touches.dispose();
  }

  void paint(
    Canvas canvas,
    Size size, {
    required double enter,
    required double focus,
    required double run,
    required double waveAt,
    required double room,
    required bool playing,
  }) {
    _dropWords();
    _size = size;
    _high = high(room);
    _t = Curves.easeOutCubic.transform(focus);
    wave = waveAt;
    final on = _mix(_onFrom, _onTo, _t);
    _rim = _rest(on, _high) * zoom;
    if (model.length == 0) return;
    final look = (
      (model, ties, size, _high, _t, _from, _to),
      (enter, waveAt, playing, zoom),
      (ink, ground, dark),
    );
    final c = centre;
    final turned = _mix(_turnFrom, _turnTo, _t);
    _body.draw(canvas, look, c, turned, (canvas) => _wheel(canvas, enter: enter, focus: focus, on: on, playing: playing),
        // Turned by a finger: as an image, which costs the same however
        // many are on it (too soft from close, where it is drawn afresh).
        image: turning && zoom < 1.5 ? (_rim * 1.42, pixels) : null);
    _labels.draw(canvas, (look, c, turned, names, title, turning), c, 0, (canvas) {
      final come = Curves.easeOutQuint.transform(_clamp01(enter * 1.25));
      _writeNames(canvas, c, _rim, -(1 - come) * 0.55 - math.pi / 2, enter, on);
    });
    _running(canvas, run, focus);
  }

  /// How far in something from chapter [ch] has come, as the light passes it.
  double _grown(int ch) => _clamp01((wave - ch + 0.5) / math.max(1, (end + 1) * 0.02));

  void _wheel(Canvas canvas, {required double enter, required double focus, required double on, required bool playing}) {
    final c = centre;
    final r2 = _rim, r1 = r2 - 9, r0 = r1 * 0.6;
    final come = Curves.easeOutQuint.transform(_clamp01(enter * 1.25));
    final turn = -(1 - come) * 0.55 - math.pi / 2;
    final n = model.length;
    final act = _picked ?? _before;
    final bins = model.nodes.first.presence.length;
    double light(int i) => _mix(_lightFrom[i], _lightTo[i], _t);

    // A well of light under the wheel, so it stands off the page (and off a
    // scene behind it).
    final glow = Color.lerp(const Color(0xFF7C90AE), act == null ? null : model.colour[act], on * 0.8) ??
        const Color(0xFF7C90AE);
    canvas.drawCircle(
      c,
      r2 * 1.4,
      Paint()
        ..shader = ui.Gradient.radial(c, r2 * 1.4, [
          Color.alphaBlend(glow.withValues(alpha: dark ? 0.16 : 0.10), ground).withValues(alpha: 0.82 * come),
          Color.alphaBlend(glow.withValues(alpha: dark ? 0.08 : 0.05), ground).withValues(alpha: 0.66 * come),
          ground.withValues(alpha: 0),
        ], const [0, 0.62, 1]),
    );

    // The book's rings: its start, its quarters, now.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 4; i++) {
      canvas.drawCircle(
          c, r0 + (r1 - r0) * i / 4, ring..color = ink.withValues(alpha: (i == 0 || i == 4 ? 0.16 : 0.07) * come));
    }

    // The groups' arcs, sweeping in.
    final sweep = Curves.easeOutCubic.transform(_clamp01((enter - 0.12) * 1.6));
    if (sweep > 0) {
      final box = Rect.fromCircle(center: c, radius: r2 + 3);
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (final a in model.arcs) {
        var bright = 0.0;
        for (var i = a.from; i <= a.to; i++) {
          bright = math.max(bright, light(i));
        }
        final from = _mid(a.from) - _wide(a.from) / 2 + turn;
        final long = math.max(0.004, _mid(a.to) + _wide(a.to) / 2 + turn - from) * sweep;
        if (dark) {
          canvas.drawArc(
              box,
              from,
              long,
              false,
              arc
                ..strokeWidth = 10
                ..color = a.colour.withValues(alpha: 0.13 * bright * bright));
        }
        canvas.drawArc(
            box,
            from,
            long,
            false,
            arc
              ..strokeWidth = 2.6
              ..color = a.colour.withValues(alpha: 0.95 * bright));
      }
    }

    // The story played: the light's rim on its way out.
    final span = end + 1.0;
    final moving = playing && wave < end;

    // The ties at rest, across the middle.
    final shownTies = Curves.easeOutCubic.transform(_clamp01((enter - 0.35) * 1.7));
    final web = _mix(_webFrom, _webTo, _t);
    if (shownTies > 0) {
      void tie(RingTie e) {
        final both = math.min(light(e.a), light(e.b));
        final rest = e.kind == LinkKind.shared ? math.min(0.10, 0.03 + e.weight * 0.004) : 0.34;
        final alpha = rest *
            (ties.length > 700 ? 0.8 : 1) *
            shownTies *
            _grown(e.fromCh) *
            (dark ? 1 : 1.25) *
            _mix(1, _mix(0.08, both > 0.9 ? 1.6 : 0.08, web), on);
        if (alpha < 0.012) return;
        _chord(e.a, e.b, c, r0 - 4, turn, 10, 1, Color.lerp(model.colour[e.a], model.colour[e.b], 0.5)!, alpha,
            e.kind == LinkKind.shared ? 0.6 : 0.9);
      }

      final ours = _picked != null && _path.isEmpty ? _picked : null;
      final shown = ties.where((e) => e.a != ours && e.b != ours).take(1500);
      if (!moving) {
        shown.forEach(tie);
        _drawPieces(canvas, light: true);
      } else {
        final key = (ties, _size, _high, (_t, _from, _to, _turnTo), (zoom, pan), shownTies, dark);
        if (_wholeFor != key) {
          _wholeFor = key;
          _growing.clear();
          for (final e in shown) {
            if (_grown(e.fromCh) >= 1) {
              tie(e);
            } else {
              _growing.add(e);
            }
          }
          final recorder = ui.PictureRecorder();
          _drawPieces(Canvas(recorder), light: true);
          _whole?.dispose();
          _whole = recorder.endRecording();
        }
        canvas.drawPicture(_whole!);
        _growing.forEach(tie);
        _drawPieces(canvas, light: true);
      }
    }

    // The spokes: the stretches of the book each is in.
    final tips = <(int, Offset, double, double)>[];
    for (var i = 0; i < n; i++) {
      final node = model.nodes[i];
      final out = Curves.easeOutCubic.transform(_clamp01(enter * 1.9 - 0.15 - 0.75 * i / n));
      if (out <= 0) continue;
      final a = _mid(i) + turn;
      final co = math.cos(a), si = math.sin(a);
      final wide = _wide(i) * r1;
      final l = light(i);
      final hot = (_lit[i] ?? 0) >= 1 ? on : 0.0;
      final chosen = i == _picked ? _t : 0.0;
      final lift = 10 * chosen + 4 * hot * (1 - chosen);
      final width = math.max(0.6, math.min(wide * 0.62, 2.6 + 2.6 * hot));
      for (var b = 0; b < bins; b++) {
        final there = node.presence[b];
        if (there == 0 || b / bins > out || b / bins * span > wave) continue;
        final from = r0 + (r1 - r0) * b / bins;
        final to = r0 + (r1 - r0) * (b + 1) / bins + (b == bins - 1 ? lift : 0.3);
        // The story played: the chapters being told are brightest.
        final edge = moving ? _clamp01(1 - (wave / span - b / bins) * 9) : 0.0;
        _piece(
          c.dx + from * co,
          c.dy + from * si,
          c.dx + to * co,
          c.dy + to * si,
          edge > 0.05 ? Color.lerp(model.colour[i], ink, (edge * 5).round() / 5 * 0.8)! : model.colour[i],
          (0.28 + 0.72 * math.sqrt(there / model.most[i])) * l,
          width,
        );
      }
      final grown = _grown(node.firstCh ?? 0);
      if (grown > 0 && _met(i)) {
        final r = math.min(model.radius(i), math.max(1.1, wide * 0.75)) * (1 + 0.5 * chosen + 0.2 * hot * (1 - chosen));
        tips.add((i, c + Offset(co, si) * (r1 + lift), r * grown, l * out * grown));
      }
    }
    _drawPieces(canvas);

    if (moving) {
      canvas.drawCircle(
          c,
          r0 + (r1 - r0) * _clamp01(wave / span),
          ring
            ..strokeWidth = 1.2
            ..color = ink.withValues(alpha: 0.5));
    }

    // Their points at the rim, the few that matter most glowing.
    final dot = Paint();
    for (final (i, p, r, l) in tips) {
      final hot = (_lit[i] ?? 0) >= 1 ? on : 0.0;
      final hub = model.rank[i] < 10;
      if (hub || hot > 0) {
        _glow(canvas, p, r * 4.5, model.colour[i], (i == _picked ? 0.5 : 0.24) * l * (hub ? 1 : hot) * (dark ? 1 : 0.6));
      }
      final pale = dark && (model.rank[i] < 6 || hot > 0.5) ? 0.35 : 0.0;
      canvas.drawCircle(
          p, r, dot..color = Color.lerp(model.colour[i], Colors.white, pale)!.withValues(alpha: _clamp01(l)));
      // One the reader may have forgotten.
      if (model.nodes[i].forgotten && _wide(i) * r1 > 3.4) {
        canvas.drawCircle(
            p,
            r + 2,
            ring
              ..strokeWidth = 0.8
              ..color = _amber.withValues(alpha: 0.5 * _clamp01(l)));
      }
    }

    _litTies(canvas, c, r0 - 4, turn, focus, enter);
  }

  /// A tie's curve from [a] to [b], bowed to the middle (the further apart,
  /// the nearer it passes), as far as [upTo] of the way, in [steps] pieces.
  void _chord(int a, int b, Offset c, double r, double turn, int steps, double upTo, Color colour, double alpha,
      double width) {
    final (p, q, s) = _curve(a, b, c, r, turn, 0);
    var x = p.dx, y = p.dy;
    for (var i = 1; i <= steps; i++) {
      final u = i / steps * upTo, v = 1 - u;
      final nx = v * v * p.dx + 2 * v * u * q.dx + u * u * s.dx;
      final ny = v * v * p.dy + 2 * v * u * q.dy + u * u * s.dy;
      _piece(x, y, nx, ny, colour, alpha, width);
      x = nx;
      y = ny;
    }
  }

  (Offset, Offset, Offset) _curve(int a, int b, Offset c, double r, double turn, double fan) {
    final from = _mid(a) + turn + fan, to = _mid(b) + turn;
    final p = c + Offset.fromDirection(from, r), s = c + Offset.fromDirection(to, r);
    final apart = _wrap(from - to).abs() / math.pi;
    final pull = 0.35 + 0.62 * (1 - apart);
    return (p, c + ((p + s) / 2 - c) * pull, s);
  }

  /// The ties of [i] start side by side across its place, in the order they
  /// go round, so they do not cross as they leave.
  double _fan(int i, int other) {
    final round = (_to.mid[other] - _to.mid[i]) / _tau;
    final turn = round - round.floorToDouble();
    return (0.5 - turn) * math.min(0.3, _wide(i) * 1.5);
  }

  /// A path through [steps] points of a tie's curve, to [upTo] of the way.
  Path _line(int a, int b, Offset c, double r, double turn, double upTo, double fan) {
    final (p, q, s) = _curve(a, b, c, r, turn, fan);
    // The first part of a quadratic curve is one itself.
    final m = Offset.lerp(p, q, upTo)!;
    final e = Offset.lerp(m, Offset.lerp(q, s, upTo)!, upTo)!;
    return Path()
      ..moveTo(p.dx, p.dy)
      ..quadraticBezierTo(m.dx, m.dy, e.dx, e.dy);
  }

  void _litLine(Canvas canvas, Path path, Color c, double alpha, {double width = 1.35}) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (dark) {
      canvas
        ..drawPath(
            path,
            paint
              ..blendMode = BlendMode.plus
              ..strokeWidth = width * 4.8
              ..color = c.withValues(alpha: 0.05 * alpha))
        ..drawPath(
            path,
            paint
              ..strokeWidth = width * 2.3
              ..color = c.withValues(alpha: 0.11 * alpha));
    }
    canvas.drawPath(
        path,
        paint
          ..blendMode = BlendMode.srcOver
          ..strokeWidth = width
          ..color = c.withValues(alpha: alpha));
  }

  /// The ties of the one picked, drawn out from them; those of the one
  /// before fading as they go. Between two: the chain, link by link.
  void _litTies(Canvas canvas, Offset c, double r, double turn, double focus, double enter) {
    if (enter < 0.6) return;
    if (_path.isNotEmpty) {
      final hops = _path.length - 1;
      for (var i = 0; i < hops; i++) {
        final k = Curves.easeOutCubic.transform(_clamp01(focus * (hops + 1) - i - 0.5));
        if (k > 0) _litLine(canvas, _line(_path[i], _path[i + 1], c, r, turn, k, 0), _amber, 1, width: 2);
      }
      return;
    }
    final gone = _before;
    if (gone != null && gone != _picked && _t < 0.7) {
      final alpha = 1 - _t / 0.7;
      for (final e in ties) {
        if (e.kind == LinkKind.shared || (e.a != gone && e.b != gone)) continue;
        final o = e.a == gone ? e.b : e.a;
        _litLine(canvas, _line(gone, o, c, r, turn, 1, 0), linkColour(e.kind), alpha * 0.9);
      }
    }
    final p = _picked;
    if (p == null) return;
    final k = Curves.easeOutCubic.transform(_clamp01((focus - 0.16) * 1.5));
    if (k <= 0) return;
    // Shared scenes under, said relations over them.
    for (final e in ties.reversed) {
      if (e.a != p && e.b != p) continue;
      final o = e.a == p ? e.b : e.a;
      final path = _line(p, o, c, r, turn, k, _fan(p, o));
      if (e.kind == LinkKind.shared) {
        canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.7
              ..color = Color.lerp(model.colour[o], model.colour[p], 0.35)!
                  .withValues(alpha: math.min(0.4, 0.14 + e.weight * 0.015)));
      } else {
        _litLine(canvas, path, linkColour(e.kind), 0.95);
      }
    }
  }

  /// Light running out along the ties of the one picked (or along the chain),
  /// [run] of three times through.
  void _running(Canvas canvas, double run, double focus) {
    if (run <= 0 || run >= 1 || focus < 0.75) return;
    final c = centre;
    final r = (_rim - 9) * 0.6 - 4;
    final fade = math.min(1.0, math.min((1 - run) * 6, (focus - 0.75) * 4));
    void spark(int a, int b, double fan, double u, Color colour) {
      final (p, q, s) = _curve(a, b, c, r, -math.pi / 2, fan);
      final v = 1 - u;
      final at = p * (v * v) + q * (2 * v * u) + s * (u * u);
      _glow(canvas, at, 6.5, Color.lerp(colour, dark ? Colors.white : colour, 0.6)!, math.sin(u * math.pi) * fade);
    }

    if (_path.isNotEmpty) {
      final along = (run * 3) % 1 * (_path.length - 1);
      final i = math.min(along.floor(), _path.length - 2);
      spark(_path[i], _path[i + 1], 0, along - i, _amber);
      return;
    }
    final p = _picked;
    if (p == null) return;
    var i = 0;
    for (final e in ties) {
      if (e.kind == LinkKind.shared || (e.a != p && e.b != p)) continue;
      if (i > 40) break;
      final o = e.a == p ? e.b : e.a;
      spark(p, o, _fan(p, o), (run * 3 + i++ * 0.37) % 1, linkColour(e.kind));
    }
  }

  /// The name over the wheel: of the one picked, or the group's.
  String? get _heading => _picked != null ? model.nodes[_picked!].name : title;

  /// The last one written, fading as what was lit is let go of.
  String? _headingWas;
  Color _headingTint = const Color(0xFF8C8C96);

  /// The names written now, none over another: at rest the best known all
  /// round; with someone picked, those tied to them.
  List<_Name> _named(double r) {
    final apart = 13.5 / r;
    final taken = <double>[];
    bool free(double a, double room) {
      for (final t in taken) {
        if (_wrap(a - t).abs() < room) return false;
      }
      return true;
    }

    final out = <_Name>[];
    if (_onTo > 0) {
      final heading = _heading;
      final p = _picked;
      var clear = 0.12;
      if (heading != null) {
        final wide = _words(heading, 20, FontWeight.w700, ink, _size.width - 48).width;
        clear = math.min(0.7, (wide / 2 + 14) / (r + 34));
      }
      final lit = [
        for (final i in _lit.keys)
          if (i != p && _met(i)) i,
      ]..sort((a, b) {
          final c = _lit[b]!.compareTo(_lit[a]!);
          return c != 0 ? c : model.rank[a].compareTo(model.rank[b]);
        });
      for (final i in lit) {
        final a = _to.mid[i] + _turnTo;
        final full = _lit[i]! >= 1;
        if (!full && names == GraphNames.none) continue;
        if (_wrap(a).abs() < clear || !free(a, apart)) continue;
        taken.add(a);
        out.add((i: i, alpha: full ? 1 : 0.62, big: full));
      }
      // Turned away from the top by hand: the one picked is named there too.
      if (p != null && _wrap(_to.mid[p] + _turnTo).abs() > 0.2) out.add((i: p, alpha: 1, big: true));
      return out;
    }
    if (names == GraphNames.none) return out;
    final most = ((names == GraphNames.all ? 60 : 26) * zoom).round();
    final order = [for (var i = 0; i < model.length; i++) i]..sort((a, b) => model.rank[a].compareTo(model.rank[b]));
    for (final i in order) {
      if (out.length >= most) break;
      if (!_met(i) || !free(_to.mid[i], apart * (names == GraphNames.all ? 1 : 1.15))) continue;
      taken.add(_to.mid[i]);
      final big = model.rank[i] < 8;
      out.add((i: i, alpha: big ? 1 : 0.72, big: big));
    }
    return out;
  }

  /// What [draw] writes, at [alpha] of its strength: as one, so the words
  /// are laid out once and not again for every step of a fade.
  void _faded(Canvas canvas, double alpha, VoidCallback draw) {
    if (alpha >= 1) return draw();
    canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: alpha));
    draw();
    canvas.restore();
  }

  void _writeNames(Canvas canvas, Offset c, double r2, double turn, double enter, double on) {
    // They come as the wheel settles; from one pick to the next, the new
    // ones fade in as it slows.
    final shown = Curves.easeOutCubic.transform(_clamp01((enter - 0.6) * 2.4)) * _clamp01((_t - 0.35) / 0.5);
    if (shown > 0.01) _faded(canvas, shown, () => _writeRound(canvas, c, r2, turn));
    if (_heading case final String now) {
      _headingWas = now;
      _headingTint = _picked != null
          ? model.colour[_picked!]
          : model.arcs.where((a) => a.group == _group).map((a) => a.colour).firstOrNull ?? ink;
    }
    final heading = _headingWas;
    if (heading == null || on < 0.2) return;
    _faded(canvas, _clamp01((on - 0.2) / 0.6), () {
      final wide = _size.width - 48;
      final front = _words(heading, 20, FontWeight.w700, Color.lerp(_headingTint, ink, 0.55)!, wide);
      final back = _words(heading, 20, FontWeight.w700, ground.withValues(alpha: 0.85), wide, halo: true);
      final where = Offset((_size.width - front.width) / 2, math.max(2, c.dy - r2 - 24 - front.height));
      back.paint(canvas, where);
      front.paint(canvas, where);
    });
  }

  static const _corner = Rect.fromLTRB(0, 0, 104, 56);

  void _writeRound(Canvas canvas, Offset c, double r2, double turn) {
    // Each cut to the room it has where it comes to rest, so it is not cut
    // afresh all the way there; turned by a finger, left whole.
    final restAt = _centreAt(_onTo, highTo);
    final restRim = _rest(_onTo, highTo) * zoom;
    for (final name in _named(r2)) {
      final a = _mid(name.i) + turn;
      final at = c + Offset.fromDirection(a, r2 + 11);
      if (at.dx < -8 || at.dy < -8 || at.dx > _size.width + 8 || at.dy > _size.height + 8) continue;
      var room = 120.0;
      if (!turning) {
        final way = Offset.fromDirection(_to.mid[name.i] + _turnTo - math.pi / 2);
        final rest = restAt + way * (restRim + 11);
        final side = (way.dx >= 0 ? _size.width - 6 - rest.dx : rest.dx - 6) / math.max(0.05, way.dx.abs());
        final end = (way.dy >= 0 ? highTo - 4 - rest.dy : rest.dy - 4) / math.max(0.05, way.dy.abs());
        room = math.min(room, math.min(side, end));
        // Short of the key's button, in the top corner.
        for (var out = 0.0; out < room; out += 6) {
          if (_corner.contains(rest + way * out)) room = out - 4;
        }
      }
      if (room < 24) continue;
      final size = name.big ? 12.0 : 11.0;
      final weight = name.big ? FontWeight.w600 : FontWeight.w500;
      final text = model.nodes[name.i].name;
      final front = _words(text, size, weight, ink.withValues(alpha: name.alpha), room);
      final back = _words(text, size, weight, ground.withValues(alpha: 0.8 * name.alpha), room, halo: true);
      final flip = math.cos(a) < 0;
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(flip ? a + math.pi : a);
      final where = Offset(flip ? -front.width : 0, -front.height / 2);
      back.paint(canvas, where);
      front.paint(canvas, where);
      canvas.restore();
    }
  }

  /// The names written, and where, for a screen reader.
  List<({int id, String name, Rect rect})> spoken() {
    if (_size.isEmpty || model.length == 0) return const [];
    return [
      for (final name in _named(_rim))
        if (pointOf(model.nodes[name.i].id) case final Offset p)
          (id: model.nodes[name.i].id, name: model.nodes[name.i].name, rect: Rect.fromCircle(center: p, radius: 24)),
    ];
  }
}

/// Something drawn, kept as a picture once it is the same twice running.
class _Kept {
  ui.Picture? _picture;
  ui.Image? _image;
  Object? _for, _last;
  Offset _at = Offset.zero;
  double _turn = 0;

  void drop() {
    _picture?.dispose();
    _image?.dispose();
    _picture = null;
    _image = null;
    _for = null;
    _last = null;
  }

  /// [draw]n as it looks by [look], round [centre] and turned by [turn]: the
  /// picture kept is moved and turned to where those now are. With [image],
  /// as an image of it: how far out from the centre, and its pixels to a dp.
  void draw(Canvas canvas, Object look, Offset centre, double turn, void Function(Canvas) draw,
      {(double, double)? image}) {
    if (_for != look) {
      if (_last != look) {
        _last = look;
        draw(canvas);
        return;
      }
      final recorder = ui.PictureRecorder();
      draw(Canvas(recorder));
      drop();
      _picture = recorder.endRecording();
      _last = look;
      _for = look;
      _at = centre;
      _turn = turn;
    }
    canvas
      ..save()
      ..translate(centre.dx, centre.dy)
      ..rotate(turn - _turn);
    if (image case (final out, final pixels)) {
      final fine = math.min(pixels, 1100 / out);
      final side = (out * 2 * fine).ceil();
      _image ??= () {
        final recorder = ui.PictureRecorder();
        Canvas(recorder)
          ..scale(fine)
          ..translate(out - _at.dx, out - _at.dy)
          ..drawPicture(_picture!);
        final small = recorder.endRecording();
        final made = small.toImageSync(side, side);
        small.dispose();
        return made;
      }();
      canvas.drawImageRect(_image!, Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
          Rect.fromLTWH(-out, -out, side / fine, side / fine), Paint()..filterQuality = FilterQuality.low);
    } else {
      canvas
        ..translate(-_at.dx, -_at.dy)
        ..drawPicture(_picture!);
    }
    canvas.restore();
  }
}

/// Pieces of line drawn together: their ends, one after another.
class _Lot {
  Float32List _at = Float32List(256);
  int n = 0;

  void add(double x1, double y1, double x2, double y2) {
    if (n + 4 > _at.length) _at = Float32List(_at.length * 2)..setAll(0, _at);
    _at[n++] = x1;
    _at[n++] = y1;
    _at[n++] = x2;
    _at[n++] = y2;
  }

  Float32List get points => Float32List.sublistView(_at, 0, n);
}

class RingPainter extends CustomPainter {
  RingPainter(
    this.scene, {
    required this.enter,
    required this.focus,
    required this.run,
    required this.wave,
    required this.room,
    required this.playing,
    required this.onPick,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final RingScene scene;
  final Animation<double> enter, focus, run, wave, room;
  final bool playing;
  final ValueChanged<int?> onPick;

  @override
  void paint(Canvas canvas, Size size) => scene.paint(
        canvas,
        size,
        enter: enter.value,
        focus: focus.value,
        run: run.value,
        waveAt: wave.value,
        room: room.value,
        playing: playing,
      );

  @override
  bool shouldRepaint(RingPainter oldDelegate) => true;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) => [
        for (final s in scene.spoken())
          CustomPainterSemantics(
            rect: s.rect,
            properties: SemanticsProperties(
              label: s.name,
              button: true,
              textDirection: TextDirection.ltr,
              onTap: () => onPick(s.id),
            ),
          ),
      ];

  @override
  bool shouldRebuildSemantics(RingPainter oldDelegate) => true;
}
