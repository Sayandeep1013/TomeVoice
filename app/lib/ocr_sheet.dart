import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'library_store.dart';
import 'ocr.dart';
import 'ocr_jobs.dart';
import 'premium.dart';
import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';
import 'morph_button.dart';

/// Offer to read [offer]'s pages with OCR: which languages they are in, the
/// download of any language data not on the phone yet, then the reading,
/// which goes on in the background (OcrJobs) and shows on the shelf. Declined,
/// a refused scan's copy goes. True when the reading has started. [note]
/// is said at the sheet's top: what an import that opens it at once has to
/// say (pictures left out of the book), which a message at the foot of the
/// screen, under the sheet, never showed.
Future<bool> offerOcr(BuildContext context, LibraryStore store, OcrOffer offer, {String? note}) async {
  await OcrJobs.instance.attach(store);
  var started = false;
  if (context.mounted) {
    started = await showModalBottomSheet<bool>(
          context: context,
          sheetAnimationStyle: sheetMotion(context),
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _OcrSheet(offer: offer, note: note),
        ) ==
        true;
  }
  if (!started) await declineOcr(offer);
  return started;
}

/// What Listen (or the book's page) does for book [e], a scan not read yet
/// or one with only a few pages of text: OCR is offered, or, when it is
/// reading the pages already, how far it is; a reading that stopped goes on.
/// [note], when given, is said first (at the top of the sheet, when it
/// opens; see [offerOcr]). True when something was said: the sheet's
/// Not now says nothing. [again]: asked for from the book's menu, every page
/// is to be read, over the words it has.
Future<bool> askForOcr(
  BuildContext context,
  LibraryStore store,
  LibraryEntry e, {
  String? note,
  bool again = false,
}) async {
  void say(String text, {bool long = false}) =>
      showSnack(context, note == null ? text : '$note\n$text', long: long || note != null);
  final jobs = OcrJobs.instance;
  await jobs.attach(store);
  if (!context.mounted) return false;
  final job = jobs.jobs.where((j) => j.id == e.id).firstOrNull;
  if (job != null) {
    if (jobs.running == job.id || jobs.waiting.contains(job.id) || jobs.making == job.id) {
      say(
        jobs.making == job.id
            ? 'OCR has read its pages: “${e.title}” is being made ready to listen to.'
            : 'OCR is reading its pages (${job.done} of ${job.pages.length}). '
                '${e.scan ? 'You can listen once they are read.' : 'The book is as it was until they are read.'}',
        long: true,
      );
      return true;
    }
    // Stopped part way: on from the page it reached.
    try {
      await jobs.resume(job);
    } on Object catch (err) {
      if (context.mounted) say(_why(err));
      return true;
    }
    if (context.mounted) say('Reading “${e.title}” with OCR again, from page ${job.done + 1}.', long: true);
    return true;
  }
  final OcrOffer? offer;
  try {
    offer = await store.ocrOfferFor(e, again: again);
  } on Object catch (err) {
    if (context.mounted) say('Could not open the PDF: $err');
    return true;
  }
  if (!context.mounted) return false;
  if (offer == null) {
    say('The PDF of “${e.title}” is no longer on the phone.');
    return true;
  }
  if (await offerOcr(context, store, offer, note: note) && context.mounted) {
    showSnack(context, 'Reading “${e.title}” with OCR. It goes on with the screen off; the shelf shows how far.',
        long: true);
    return true;
  }
  return false;
}

/// "0.8 MB".
String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// "Bengali", "Bengali and English", "Bengali, Hindi and English".
String _names(List<OcrLanguage> languages) {
  final names = [for (final l in languages) l.name];
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// What went wrong, as the reader can act on it.
String _why(Object e) => switch (e) {
      SocketException() || HttpException() || TimeoutException() =>
        'The language data could not be downloaded. Check the internet connection and try again.',
      FormatException(:final message) => message,
      PlatformException(:final message, :final code) => message ?? code,
      _ => '$e',
    };

Future<int> _countToRead(Map<String, Object?> pdf) => Isolate.run(() => ocrPagesToRead(pdf).length);

class _OcrSheet extends StatefulWidget {
  const _OcrSheet({required this.offer, this.note});

  final OcrOffer offer;

  /// See [offerOcr].
  final String? note;

  @override
  State<_OcrSheet> createState() => _OcrSheetState();
}

class _OcrSheetState extends State<_OcrSheet> {
  final _data = OcrData.instance;

  /// The book's language, alone: what a scan is first offered in; the last
  /// ones picked, or the app's, when the book does not say.
  late final List<OcrLanguage> _picked = defaultOcrLanguages(
    book: widget.offer.language,
    app: WidgetsBinding.instance.platformDispatcher.locale.languageCode,
    last: _data.lastPicked(),
  );

  /// The chips: those offered, then Bengali, Hindi and English, then any
  /// picked from the whole list.
  late final List<OcrLanguage> _shown = [
    ..._picked,
    for (final code in featuredOcrLanguages)
      if (ocrLanguageByCode(code) case final l? when !_picked.contains(l)) l,
  ];

  /// Pages OCR is to read, once counted.
  int? _toRead;

  /// The language data's download, 0 to 1, while it comes.
  double? _progress;
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _data.addListener(_changed);
    if (widget.offer.again) {
      _toRead = widget.offer.pageCount;
    } else {
      unawaited(_countToRead(widget.offer.pdf).then((n) {
        if (mounted) setState(() => _toRead = n);
      }));
    }
  }

  @override
  void dispose() {
    _data.removeListener(_changed);
    // Swiped away: a download for it stops.
    if (_busy) {
      for (final l in _picked) {
        _data.cancel(l);
      }
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// More pages than are read free, or the rest after those: Premium's.
  bool get _past => widget.offer.left != null || (_toRead ?? widget.offer.pageCount) > ocrFreePages;

  /// Read its pages, or only the [first] few of them.
  Future<void> _read({int? first}) async {
    if (_picked.isEmpty || _busy) return;
    if (first == null && _past) {
      final may = await premiumGate(
        context,
        PremiumFeature.ocrEveryPage,
        once: widget.offer.again
            ? 'Read all of this book'
            : widget.offer.left == null
            ? 'Read all of this scan'
            : 'Read the rest of this scan',
      );
      if (!may || !mounted) return;
    }
    setState(() {
      _busy = true;
      _problem = null;
      _progress = null;
    });
    try {
      await _data.ensure(_picked, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      // Swiped away while the data came: not read after all.
      if (!mounted) return;
      await OcrJobs.instance.start(widget.offer, _picked, first: first);
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = null;
        _problem = e is OcrDownloadCancelled ? null : _why(e);
      });
    }
  }

  void _notNow() {
    for (final l in _picked) {
      _data.cancel(l);
    }
    Navigator.pop(context, false);
  }

  Future<void> _more() async {
    final picked = await showModalBottomSheet<List<OcrLanguage>>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LanguageList(picked: _picked),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _picked
        ..clear()
        ..addAll(picked);
      _shown.addAll([for (final l in picked) if (!_shown.contains(l)) l]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final body = Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    final pages = offer.pageCount;
    final title = offer.title;
    final toRead = _toRead;
    final missing = [for (final l in _picked) if (!_data.installed(l)) l];
    final left = offer.left;
    final what = left != null
        ? 'OCR has read the first pages of “$title”. ${left.length} of its $pages pages ${left.length == 1 ? 'is' : 'are'} still to be read.'
        : offer.scan
        ? '“$title” is scanned: its ${pages == 1 ? 'page is a picture' : '$pages pages are pictures'}. You can read them as they are; '
            'to listen to it, its words are read first.'
        : offer.imported
        ? 'Most pages of “$title” are pictures: ${toRead ?? 'most'} of its $pages pages have no text in them.'
        : '“$title” is scanned: its ${pages == 1 ? 'page is a picture' : '$pages pages are pictures'}, with no text in them.';
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              left != null ? 'Read the rest?' : offer.again ? 'Read it with OCR?' : offer.scan ? 'Listen to a scan?' : (offer.imported ? 'Read the pictures too?' : 'Read it with OCR?'),
              subtitle: 'Text recognition, on this phone',
              trailing: Icon(Icons.document_scanner_outlined, color: Skin.accentInkOf(context)),
            ),
            // What the import has to say first (pictures left out of the
            // book): said here, where it is seen.
            if (widget.note case final note?)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                child: Text(note, style: Skin.ui(size: 14, weight: FontWeight.w500, color: Skin.dangerOn(context))),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
              child: Text(
                offer.again
                    ? '${offer.over ? 'If the words of “$title” come out wrong, OCR can read them off its ${pages == 1 ? 'page' : '$pages pages'} instead' : 'OCR can read ${pages == 1 ? 'the page' : 'the $pages pages'} of “$title” again, in another language if the first was wrong'}, '
                        'here on the phone, a few seconds a page, with the screen off too. What it reads may have mistakes'
                        '${offer.over ? ': the PDF’s own words are kept, to go back to from the book’s menu.' : '.'}'
                    : '$what TomeVoice can read the words in them (OCR) here on the phone, a few seconds a page, '
                'with the screen off too. What it reads may have mistakes.'
                // Said plainly: with nothing to read, Not now adds nothing.
                '${offer.imported ? '' : ' Without it there are no words to read aloud, so Not now leaves it out of your library.'}',
                style: body,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
              child: Eyebrow('Language of its pages'),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final l in _shown)
                    FilterChip(
                      label: Text(l.label),
                      selected: _picked.contains(l),
                      onSelected: _busy
                          ? null
                          : (on) => setState(() {
                                if (on) {
                                  _picked.add(l);
                                } else {
                                  _picked.remove(l);
                                }
                              }),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('More languages'),
                    onPressed: _busy ? null : _more,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
              child: Text(
                [
                  if (_picked.isEmpty) 'Pick the language its pages are in.',
                  if (_picked.length > 1) 'Pick two only when the pages mix them: it is slower, and a word it is unsure of may come out in the other language.',
                  // Its Contrast, set under its real pages: OCR reads with it.
                  if ((ListeningPrefs.loaded?.pdfLookOf(offer.bookId).contrast ?? 0) > 0)
                    'Its Contrast is up, so each page is made clearer before it is read. '
                        'Pages read already are not read again.',
                  if (missing.isNotEmpty)
                    'First downloads the ${_names(missing)} language data (${_size(missing.fold(0, (n, l) => n + l.bytes))}), once.',
                ].join(' '),
                style: faint,
              ),
            ),
            if (_progress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
                child: Progress(_progress!),
              ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
                child: Text(_problem!,
                    style: Skin.ui(size: 14, weight: FontWeight.w500, color: Skin.dangerOn(context))),
              ),
            // The free choice, where reading all of it is locked.
            if (_past && left == null && !premiumOwned)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, 0),
                child: OutlinedButton(
                  onPressed: _picked.isEmpty || _busy ? null : () => unawaited(_read(first: ocrFreePages)),
                  child: const Text('Read the first $ocrFreePages pages, free'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.m),
              // Side by side when they fit; with a large font, the main
              // button goes under, to the right.
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                overflowSpacing: Gap.s,
                children: [
                  TextButton(onPressed: _notNow, child: const Text('Not now')),
                  // Past its first 30 pages, a scan read whole is
                  // Premium's: a lock beside the button.
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_past) ...[
                        const PremiumMark(size: 16),
                        const SizedBox(width: Gap.s),
                      ],
                      // Pressed, it becomes its own progress: the language
                      // data coming, then the reading starting.
                      Flexible(
                        child: MorphButton(
                          label: left == null ? 'Read it with OCR' : 'Read the rest',
                          icon: Icons.document_scanner_outlined,
                          onPressed: _picked.isEmpty ? null : _read,
                          state: _busy ? WorkState.busy : WorkState.idle,
                          progress: _progress,
                          busyLabel: _progress == null ? 'Starting' : 'Downloading ${(_progress! * 100).round()}%',
                        ),
                      ),
                    ],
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

/// Every language OCR reads, to tick; pops the ones ticked, in the order
/// they were picked.
class _LanguageList extends StatefulWidget {
  const _LanguageList({required this.picked});

  final List<OcrLanguage> picked;

  @override
  State<_LanguageList> createState() => _LanguageListState();
}

class _LanguageListState extends State<_LanguageList> {
  late final _picked = [...widget.picked];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final l in ocrLanguages)
        if (q.isEmpty || l.label.toLowerCase().contains(q) || l.code.contains(q)) l,
    ];
    final accent = Skin.accentMarkOf(context);
    return FractionallySizedBox(
      heightFactor: 0.85,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Languages of its pages', subtitle: 'Each is a small download, once'),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
            child: SearchField(hint: 'Find a language', onChanged: (v) => setState(() => _query = v)),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final l in shown)
                  CheckboxListTile(
                    value: _picked.contains(l),
                    activeColor: accent,
                    contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                    title: Text(l.label, style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context))),
                    subtitle: Text(
                      OcrData.instance.installed(l) ? 'On the phone' : _size(l.bytes),
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                    onChanged: (on) => setState(() {
                      if (on == true) {
                        _picked.add(l);
                      } else {
                        _picked.remove(l);
                      }
                    }),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.m),
              child: FilledButton(
                onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked),
                child: Text(_picked.isEmpty ? 'Pick a language' : 'Read in ${_names(_picked)}'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The scans being read, on the shelf: how far the one being read has got,
/// with Stop; one that stopped, with Go on and Discard; nothing when there
/// are none. Says when a book is ready.
///
/// It sits over the shelf in a column that gives it all the height it asks
/// for, so it is held to a third of the screen: a long message scrolls in
/// it, its buttons stay on it, and a card that could not be drawn (once a
/// 100,000 px error box) leaves the shelf below it.
class OcrProgressCard extends StatelessWidget {
  const OcrProgressCard({super.key});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
        child: const _OcrCard(),
      );
}

class _OcrCard extends StatefulWidget {
  const _OcrCard();

  @override
  State<_OcrCard> createState() => _OcrCardState();
}

class _OcrCardState extends State<_OcrCard> {
  final _jobs = OcrJobs.instance;
  StreamSubscription<String>? _news;

  @override
  void initState() {
    super.initState();
    _jobs.addListener(_changed);
    _news = _jobs.news.listen((m) {
      if (mounted) showSnack(context, m, long: true);
    });
  }

  @override
  void dispose() {
    _jobs.removeListener(_changed);
    unawaited(_news?.cancel());
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _goOn(OcrJob job) async {
    try {
      await _jobs.resume(job);
    } on Object catch (e) {
      if (mounted) showSnack(context, _why(e), long: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = _jobs.shown;
    return AnimatedSize(
      duration: Motion.of(context, Motion.standard),
      curve: Motion.out,
      alignment: Alignment.topCenter,
      child: job == null ? const SizedBox(width: double.infinity) : _card(context, job),
    );
  }

  Widget _card(BuildContext context, OcrJob job) {
    final reading = _jobs.running == job.id;
    final making = _jobs.making == job.id;
    final waiting = _jobs.waiting.contains(job.id);
    final quiet = Skin.inkSoftOn(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
      child: Container(
        padding: const EdgeInsets.fromLTRB(Gap.l, 14, Gap.s, 6),
        decoration: BoxDecoration(
          color: Skin.capsuleOn(context),
          borderRadius: BorderRadius.circular(Radii.row + 4),
          border: Border.all(color: Skin.outlineOn(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // What it says scrolls, and is drawn on its own: whatever it
            // comes to, the buttons under it stay.
            Flexible(
              child: SingleChildScrollView(
                child: _ScanLines(
                  job: job,
                  reading: reading,
                  making: making,
                  waiting: waiting,
                  stopping: _jobs.stopping,
                  others: _jobs.jobs.length - 1,
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (reading || waiting)
                  TextButton(onPressed: _jobs.stopping ? null : _jobs.stop, child: const Text('Stop'))
                else if (!making) ...[
                  TextButton(
                    onPressed: () => _jobs.discard(job),
                    child: Text('Discard', style: TextStyle(color: quiet)),
                  ),
                  TextButton(onPressed: () => _goOn(job), child: const Text('Go on')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A scan's name, how far it is, why it stopped, and its bar.
class _ScanLines extends StatelessWidget {
  const _ScanLines({
    required this.job,
    required this.reading,
    required this.making,
    required this.waiting,
    required this.stopping,
    required this.others,
  });

  final OcrJob job;
  final bool reading;
  final bool making;
  final bool waiting;
  final bool stopping;
  final int others;

  @override
  Widget build(BuildContext context) {
    final total = job.pages.length;
    // A scan with no page to read (an older build made some) is at none.
    final page = total == 0 ? '' : ' page ${(job.done + 1).clamp(1, total)} of $total';
    final String status;
    if (making) {
      status = 'Making it into a book…';
    } else if (reading) {
      status = stopping ? 'Stopping after this page…' : 'Reading$page';
    } else if (waiting) {
      status = 'Waiting its turn';
    } else {
      status = total == 0 ? 'Stopped' : 'Stopped at$page';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: Gap.s),
          child: Text(
            'OCR: ${job.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Skin.title(context, size: 17),
          ),
        ),
        const SizedBox(height: Gap.xs),
        Eyebrow([status, if (others > 0) '$others more ${others == 1 ? 'scan' : 'scans'}'].join(' · ')),
        if (job.error != null && !reading && !making) ...[
          const SizedBox(height: Gap.xs),
          Text(job.error!, style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
        ],
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(right: Gap.s),
          child: making
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: const LinearProgressIndicator(minHeight: 4),
                )
              : Progress(total == 0 ? 1 : job.done / total, height: 4),
        ),
      ],
    );
  }
}
