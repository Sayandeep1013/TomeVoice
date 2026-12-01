import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show PdfColumns;

import 'book_tint.dart';
import 'listen_sheet.dart' show LabeledSlider;
import 'pdf_look.dart';
import 'prefs.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

const _svc = SpeechService();

/// "8%".
String _percent(double v) => '${(v * 100).round()}%';

/// How [m] cuts a page, in a few words.
String ownMarginsLabel(OwnMargins m) =>
    'Top ${_percent(m.top)}, bottom ${_percent(m.bottom)}, left ${_percent(m.left)}, right ${_percent(m.right)}'
    '${m.mirror ? ', mirrored on facing pages' : ''}';

/// A book's real pages as it has them, under Show the real pages in the
/// reader's settings: its margins (whole, cut by TomeVoice, or the reader's
/// own, set over one of its pages) and its contrast. Kept for this book
/// only; choosing Whole or Cut is also what books not set yet start with,
/// as Crop margins was for every book.
class PdfPageControls extends StatefulWidget {
  const PdfPageControls({
    super.key,
    required this.prefs,
    required this.bookId,
    required this.onChanged,
    this.path,
    this.page,
    this.textPdf = false,
  });

  final ListeningPrefs prefs;
  final String bookId;

  /// The PDF and the page shown now: the reader's own margins are set over
  /// it. Without them, Your own keeps the margins it has.
  final String? path;
  final int Function()? page;

  /// The book's text is the PDF's own (not a scan's): its columns can be
  /// changed, on its page.
  final bool textPdf;
  final VoidCallback onChanged;

  @override
  State<PdfPageControls> createState() => _PdfPageControlsState();
}

class _PdfPageControlsState extends State<PdfPageControls> {
  ListeningPrefs get _prefs => widget.prefs;
  PdfLook get _look => _prefs.pdfLookOf(widget.bookId);

  void _keep(PdfLook look) {
    setState(() => _prefs.setPdfLook(widget.bookId, look));
    _prefs.save();
    widget.onChanged();
  }

  Future<void> _setMargins(PageMargins m) async {
    if (m != PageMargins.own) {
      _keep(_look.copyWith(margins: m));
      return;
    }
    final path = widget.path;
    if (path == null) {
      _keep(_look.copyWith(margins: m));
      return;
    }
    // Set over a page first; Cancel leaves the margins as they were.
    final own = await showOwnMargins(context, path: path, page: widget.page?.call() ?? 0, start: _look.own);
    if (own == null || !mounted) return;
    _keep(_look.copyWith(margins: PageMargins.own, own: own));
  }

  Future<void> _editOwn() async {
    final path = widget.path;
    if (path == null) return;
    final own = await showOwnMargins(context, path: path, page: widget.page?.call() ?? 0, start: _look.own);
    if (own == null || !mounted) return;
    _keep(_look.copyWith(margins: PageMargins.own, own: own));
  }

  /// The slider moved: the pages follow at once, kept when it is let go.
  void _contrast(double v, {bool keep = false}) {
    final to = v < 0.03 ? 0.0 : v;
    setState(() => _prefs.setPdfLook(widget.bookId, _look.copyWith(contrast: to)));
    pdfLookMoved.value++;
    if (keep) {
      _prefs.save();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    final look = _look;
    final margins = _prefs.marginsFor(widget.bookId);
    String said(double v) => v <= 0 ? 'Off' : _percent(v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Gap.m),
        const Eyebrow('Page margins'),
        const SizedBox(height: Gap.s),
        ChoiceRow<PageMargins>(
          options: const [(PageMargins.off, 'Whole'), (PageMargins.auto, 'Cut'), (PageMargins.own, 'Your own')],
          value: margins,
          onChanged: (m) => unawaited(_setMargins(m)),
        ),
        const SizedBox(height: Gap.s),
        Text(
          switch (margins) {
            PageMargins.off => 'Each page as printed, margins and all.',
            PageMargins.auto => 'The white edges cut away, so the print is larger. Pictures stay whole.',
            PageMargins.own => 'Cut where you set them. ${ownMarginsLabel(look.own)}.',
          },
          style: faint,
        ),
        if (margins == PageMargins.own && widget.path != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => unawaited(_editOwn()),
              icon: const Icon(Icons.crop_rounded, size: 18),
              label: const Text('Change your margins'),
            ),
          ),
        const SizedBox(height: Gap.l),
        LabeledSlider(
          label: 'Contrast',
          value: look.contrast,
          min: 0,
          max: 1,
          display: said(look.contrast),
          spoken: said,
          // OCR is only for a scan's pages: a PDF's own text is not read
          // from its pictures.
          note: widget.textPdf
              ? 'Faint print darker and the paper whiter, for a pale page.'
              : 'Faint print darker and the paper whiter, for a pale scan. OCR reads the pages this way too; '
                  'pages it has read already are not read again.',
          onChanged: _contrast,
          onChangeEnd: (v) => _contrast(v, keep: true),
        ),
        if (widget.textPdf) ...[
          const SizedBox(height: Gap.xs),
          Text(
            'Two columns read in the wrong order? Columns, on the book\'s page, reads its text again.',
            style: faint,
          ),
        ],
      ],
    );
  }
}

/// The reader's own margins for a book, set over page [page] of the PDF at
/// [path], starting from [start]: an edge dragged on the page, or each side
/// by its slider, with where TomeVoice finds the print outlined. Other
/// pages can be looked at as they are set. The margins set (Done), or null
/// (the sheet closed).
Future<OwnMargins?> showOwnMargins(
  BuildContext context, {
  required String path,
  required int page,
  required OwnMargins start,
}) =>
    showModalBottomSheet<OwnMargins>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => carryTint(context, _OwnMarginsSheet(path: path, page: page, start: start)),
    );

class _OwnMarginsSheet extends StatefulWidget {
  const _OwnMarginsSheet({required this.path, required this.page, required this.start});

  final String path;
  final int page;
  final OwnMargins start;

  @override
  State<_OwnMarginsSheet> createState() => _OwnMarginsSheetState();
}

/// An edge of the part kept, being dragged.
enum _Edge { left, top, right, bottom }

class _OwnMarginsSheetState extends State<_OwnMarginsSheet> {
  late OwnMargins _m = widget.start;
  late int _page = widget.page;
  int _pages = 0;
  List<double> _aspects = const [];

  /// The page drawn, and where its print lies (fractions of it); null
  /// until found, or where it could not be.
  String? _file;
  Rect? _print;
  bool _failed = false;

  /// Each page asked for is numbered: only the last one asked is shown.
  int _asked = 0;

  _Edge? _dragging;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final info = await _svc.pdfInfo(widget.path);
      if (!mounted) return;
      setState(() {
        _pages = info.pages;
        _aspects = info.aspects;
        _page = _page.clamp(0, math.max(0, info.pages - 1));
      });
      await _show(_page);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Page [page] drawn, and its print found.
  Future<void> _show(int page) async {
    final asked = ++_asked;
    setState(() {
      _page = page;
      _file = null;
      _print = null;
    });
    try {
      final file = await _svc.pdfRender(widget.path, page, 900);
      if (!mounted || asked != _asked) return;
      setState(() => _file = file);
      final print = (await _svc.pdfPrint(widget.path, [page])).single;
      if (mounted && asked == _asked) setState(() => _print = print);
    } on Object {
      if (mounted && asked == _asked && _file == null) setState(() => _failed = true);
    }
  }

  double get _aspect => _page < _aspects.length && _aspects[_page] > 0 ? _aspects[_page] : 0.75;

  /// The part kept of the page shown.
  Rect get _part => _m.partOf(_page);

  void _set({double? left, double? top, double? right, double? bottom, bool? mirror}) =>
      setState(() => _m = _m.setOn(_page, left: left, top: top, right: right, bottom: bottom, mirror: mirror));

  /// The edge of the part kept nearest [at] (in a page drawn [size]), if
  /// one is near enough to take.
  _Edge? _edgeAt(Offset at, Size size) {
    final p = _part;
    final near = <_Edge, double>{
      _Edge.left: (at.dx - p.left * size.width).abs(),
      _Edge.right: (at.dx - p.right * size.width).abs(),
      _Edge.top: (at.dy - p.top * size.height).abs(),
      _Edge.bottom: (at.dy - p.bottom * size.height).abs(),
    };
    final best = near.entries.reduce((a, b) => b.value < a.value ? b : a);
    return best.value <= 36 ? best.key : null;
  }

  void _drag(Offset at, Size size) {
    final x = (at.dx / size.width).clamp(0.0, 1.0), y = (at.dy / size.height).clamp(0.0, 1.0);
    switch (_dragging) {
      case _Edge.left:
        _set(left: x);
      case _Edge.right:
        _set(right: 1 - x);
      case _Edge.top:
        _set(top: y);
      case _Edge.bottom:
        _set(bottom: 1 - y);
      case null:
    }
  }

  @override
  Widget build(BuildContext context) {
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    final part = _part;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader('Your own margins', subtitle: _pages == 0 ? null : 'Page ${_page + 1} of $_pages'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: _preview(context),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, 0),
              child: Text(
                'Drag an edge, or use the sliders. The shaded edges are cut away; the thin box is where the print was found.',
                style: faint,
              ),
            ),
            if (_pages > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
                child: StepperControl(
                  value: 'Page ${_page + 1}',
                  minusTooltip: 'Previous page',
                  plusTooltip: 'Next page',
                  valueStyle: Skin.ui(size: 16, weight: FontWeight.w700, color: Skin.inkOn(context), tabular: true),
                  onMinus: _page > 0 ? () => unawaited(_show(_page - 1)) : null,
                  onPlus: _page < _pages - 1 ? () => unawaited(_show(_page + 1)) : null,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (side, value, set) in [
                    ('Top', part.top, (double v) => _set(top: v)),
                    ('Bottom', 1 - part.bottom, (double v) => _set(bottom: v)),
                    ('Left', part.left, (double v) => _set(left: v)),
                    ('Right', 1 - part.right, (double v) => _set(right: v)),
                  ])
                    LabeledSlider(
                      label: side,
                      value: value,
                      min: 0,
                      max: OwnMargins.most,
                      display: _percent(value),
                      spoken: _percent,
                      onChanged: set,
                      onChangeEnd: set,
                    ),
                  SwitchRow(
                    title: 'Mirror on facing pages',
                    subtitle: 'Left and right swap on every other page, as in a printed book',
                    value: _m.mirror,
                    padding: EdgeInsets.zero,
                    onChanged: (v) => _set(mirror: v),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.m),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _print == null
                        ? null
                        : () => setState(() => _m = OwnMargins.around(_print!, _page, mirror: _m.mirror)),
                    child: const Text('Fit to the print'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, _m),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The page as it is drawn, the edges cut away shaded over it.
  Widget _preview(BuildContext context) {
    final tall = MediaQuery.sizeOf(context).height * 0.42;
    return LayoutBuilder(
      builder: (context, box) {
        var w = box.maxWidth;
        var h = w / _aspect;
        if (h > tall) {
          h = tall;
          w = h * _aspect;
        }
        final size = Size(w, h);
        final file = _file;
        return Center(
          child: SizedBox(
            width: w,
            height: h,
            // An edge is taken as soon as a finger is down on it: the sheet
            // (dragged down to close, or scrolled) would take an up or down
            // drag first, so the top and bottom edges could not be moved.
            // Anywhere else on the page the sheet scrolls as usual.
            child: RawGestureDetector(
              key: const ValueKey('own-margins-page'),
              gestures: {
                _EdgeDrag: GestureRecognizerFactoryWithHandlers<_EdgeDrag>(
                  () => _EdgeDrag(),
                  (r) => r
                    ..near = ((at) => _edgeAt(at, size) != null)
                    ..onStart = ((d) => _dragging = _edgeAt(d.localPosition, size))
                    ..onUpdate = ((d) => _drag(d.localPosition, size))
                    ..onEnd = ((_) => _dragging = null)
                    ..onCancel = (() => _dragging = null),
                ),
              },
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.white, boxShadow: Skin.lift(context)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (file != null)
                      Image.file(
                        File(file),
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (context, error, stack) => Center(
                          child: Text('This page cannot be shown.',
                              textAlign: TextAlign.center, style: Skin.label(context, size: 13)),
                        ),
                      )
                    else
                      Center(
                        child: _failed
                            ? Padding(
                                padding: const EdgeInsets.all(Gap.l),
                                child: Text('This page cannot be shown.',
                                    textAlign: TextAlign.center, style: Skin.label(context, size: 13)),
                              )
                            : SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentMarkOf(context)),
                              ),
                      ),
                    CustomPaint(
                      painter: _MarginsPainter(
                        part: _part,
                        print: _print,
                        edge: Skin.accentMarkOf(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A drag that starts on an edge of the part kept ([near]): taken at once,
/// before the sheet it is in can take it for its own drag or scroll. A
/// finger down anywhere else is not followed.
class _EdgeDrag extends PanGestureRecognizer {
  bool Function(Offset at) near = _nowhere;

  static bool _nowhere(Offset _) => false;

  @override
  bool isPointerAllowed(PointerEvent event) => near(event.localPosition) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// The edges cut away shaded, the part kept outlined with a grip on each
/// side, and where the print lies in a thin box.
class _MarginsPainter extends CustomPainter {
  const _MarginsPainter({required this.part, required this.print, required this.edge});

  final Rect part;
  final Rect? print;
  final Color edge;

  Rect _on(Rect r, Size s) => Rect.fromLTRB(r.left * s.width, r.top * s.height, r.right * s.width, r.bottom * s.height);

  @override
  void paint(Canvas canvas, Size size) {
    final kept = _on(part, size);
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(kept);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: 0.42));
    final p = print;
    if (p != null) {
      canvas.drawRect(
        _on(p, size),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFF2F80ED).withValues(alpha: 0.8),
      );
    }
    canvas.drawRect(
      kept,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = edge,
    );
    final grip = Paint()
      ..color = edge
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    const half = 14.0;
    final c = kept.center;
    canvas
      ..drawLine(Offset(c.dx - half, kept.top), Offset(c.dx + half, kept.top), grip)
      ..drawLine(Offset(c.dx - half, kept.bottom), Offset(c.dx + half, kept.bottom), grip)
      ..drawLine(Offset(kept.left, c.dy - half), Offset(kept.left, c.dy + half), grip)
      ..drawLine(Offset(kept.right, c.dy - half), Offset(kept.right, c.dy + half), grip);
  }

  @override
  bool shouldRepaint(_MarginsPainter old) => old.part != part || old.print != print || old.edge != edge;
}

/// How a PDF's columns are read, in a few words: its page's Columns row
/// says this.
String pdfColumnsLabel(PdfColumns c) => switch (c) {
      PdfColumns.auto => 'Found by TomeVoice',
      PdfColumns.one => 'One column, read straight across',
      PdfColumns.two => 'Two columns, left then right',
    };

/// How a PDF book's lines side by side are read: found by TomeVoice, one
/// column, or two. Said first: changing it reads the book's text again.
/// The choice made, or null for none (Cancel, or the one the book has).
Future<PdfColumns?> showPdfColumns(BuildContext context, {required String title, required PdfColumns current}) =>
    showModalBottomSheet<PdfColumns>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => carryTint(context, _ColumnsSheet(title: title, current: current)),
    );

class _ColumnsSheet extends StatefulWidget {
  const _ColumnsSheet({required this.title, required this.current});

  final String title;
  final PdfColumns current;

  @override
  State<_ColumnsSheet> createState() => _ColumnsSheetState();
}

class _ColumnsSheetState extends State<_ColumnsSheet> {
  late PdfColumns _columns = widget.current;

  @override
  Widget build(BuildContext context) {
    final body = Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader('Columns', subtitle: widget.title),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
              child: Text(
                'How lines set side by side on its pages are read aloud. TomeVoice finds two columns where a page '
                'plainly has them; you can say instead.',
                style: body,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: ChoiceRow<PdfColumns>(
                options: const [(PdfColumns.auto, 'Automatic'), (PdfColumns.one, 'One'), (PdfColumns.two, 'Two')],
                value: _columns,
                onChanged: (c) => setState(() => _columns = c),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
              child: Text(
                switch (_columns) {
                  PdfColumns.auto => 'Two columns where a page plainly has them, else one.',
                  PdfColumns.one => 'Every page read straight across, as its lines were drawn: for a page taken '
                      'for two columns that is not.',
                  PdfColumns.two => 'Every page read down its left column, then its right. A title across both '
                      'is read where it is.',
                },
                style: body,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, 0),
              child: Text(
                'The book\'s text is read again from its file. Your place, bookmarks and quotes stay with their words.',
                style: faint,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.m),
              child: Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const Spacer(),
                  FilledButton(
                    onPressed: _columns == widget.current ? null : () => Navigator.pop(context, _columns),
                    child: const Text('Read it again'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
