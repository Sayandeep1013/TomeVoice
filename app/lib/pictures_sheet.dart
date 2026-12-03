import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'pictures.dart';
import 'speech_service.dart' show PickedFile;
import 'theme.dart';
import 'ui.dart';

// The sheet a book of pictures is made in: its name, and its pages as small
// pictures in the order they will go, to put right before the book is made
// (a page dragged to its place, one taken out). Picked pictures, shared
// ones and photos taken in the app all come here.

/// What the reader settled on: the book's name, and its pages in order.
typedef PicturesBook = ({String title, List<PickedFile> pages});

/// The pages sheet for [pictures], in the order given (by name: see
/// [inPageOrder]). With [takeAnother] (photos taken in the app), Take
/// another adds one more at the end. Null if closed.
Future<PicturesBook?> askPicturesBook(
  BuildContext context,
  List<PickedFile> pictures, {
  Future<PickedFile?> Function()? takeAnother,
}) =>
    showModalBottomSheet<PicturesBook>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      // Photos taken here go with the sheet: not closed by a stray swipe
      // down, which closes it without asking (see PicturesSheet's PopScope).
      enableDrag: takeAnother == null,
      builder: (_) => PicturesSheet(pictures: pictures, takeAnother: takeAnother),
    );

/// What the sheet says of the book under its name.
String picturesNote(int pages) => pages == 1
    ? 'The picture becomes a page. Then TomeVoice can read its words with OCR, to listen to.'
    : 'The $pages pictures become its pages, in this order: drag one to move it. '
        'Then TomeVoice can read their words with OCR, to listen to.';

class PicturesSheet extends StatefulWidget {
  const PicturesSheet({super.key, required this.pictures, this.takeAnother});

  final List<PickedFile> pictures;
  final Future<PickedFile?> Function()? takeAnother;

  @override
  State<PicturesSheet> createState() => _PicturesSheetState();
}

class _PicturesSheetState extends State<PicturesSheet> {
  /// Each page's row is this tall: the list knows its length without
  /// building a row for each of a hundred pages.
  static const _row = 72.0;

  late List<PickedFile> _pages = widget.pictures;
  late final TextEditingController _name =
      TextEditingController(text: picturesTitle(widget.pictures, DateTime.now()));
  final _scroll = ScrollController();

  /// The camera app is open for the next photo.
  bool _taking = false;

  /// Why the last photo did not come.
  String? _problem;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _another() async {
    final take = widget.takeAnother;
    if (take == null || _taking) return;
    setState(() {
      _taking = true;
      _problem = null;
    });
    try {
      final photo = await take();
      if (!mounted || photo == null) return;
      setState(() => _pages = [..._pages, photo]);
      // The new page in view, at the foot of the list.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _scroll.hasClients) {
        unawaited(_scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: Motion.of(context, Motion.standard), curve: Motion.out));
      }
    } on PlatformException catch (e) {
      if (mounted) setState(() => _problem = e.message ?? e.code);
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  /// Closed without the book (Back, or a tap above the sheet): the photos
  /// taken here are deleted with it, so that is asked first.
  Future<void> _leave() async {
    final n = _pages.length;
    final go = await confirm(
      context,
      title: 'Discard the photos?',
      body: n == 1
          ? 'The photo taken for this book is deleted, and no book is made.'
          : 'The $n photos taken for this book are deleted, and no book is made.',
      action: 'Discard',
    );
    if (go && mounted) Navigator.pop(context);
  }

  void _done() {
    final title = _name.text.trim();
    if (title.isEmpty || _pages.isEmpty) return;
    Navigator.pop<PicturesBook>(context, (title: title, pages: _pages));
  }

  Widget _lifted(Widget child, int index, Animation<double> animation) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) => Material(
          color: Skin.raisedOn(context),
          elevation: 6 * Motion.out.transform(animation.value),
          borderRadius: BorderRadius.circular(Radii.row),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4);
    final n = _pages.length;
    final named = _name.text.trim().isNotEmpty;
    // Taller rows with a larger font, so a page's number and name still fit.
    final row = math.max(_row, _row * MediaQuery.textScalerOf(context).scale(15) / 15);
    final sheet = Padding(
      // Above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader('Name this book', subtitle: n == 1 ? '1 page' : '$n pages'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: FormFields(
                children: [
                  TextField(
                    autofillHints: null, // nothing to autofill (it offered a phone number)
                    controller: _name,
                    textCapitalization: TextCapitalization.sentences,
                    style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context)),
                    decoration: const InputDecoration(labelText: 'Name'),
                    onSubmitted: (_) => _done(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ReorderableListView.builder(
                scrollController: _scroll,
                shrinkWrap: true,
                itemExtent: row,
                // Scrolls away with the pages: on a short screen, with a
                // large font or the keyboard up, the name and Make the book
                // still have room.
                header: Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xl - Gap.m, Gap.m, Gap.xl - Gap.m, Gap.s),
                  child: Text(picturesNote(n), style: faint),
                ),
                padding: const EdgeInsets.symmetric(horizontal: Gap.m),
                buildDefaultDragHandles: false,
                proxyDecorator: _lifted,
                itemCount: n,
                onReorderItem: (from, to) => setState(() => _pages = movedPage(_pages, from, to)),
                itemBuilder: (context, i) => _PageRow(
                  key: ValueKey(_pages[i].path),
                  picture: _pages[i],
                  index: i,
                  onRemove: n > 1 ? () => setState(() => _pages = withoutPage(_pages, i)) : null,
                ),
              ),
            ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, 0),
                child: Text(_problem!, style: faint.copyWith(color: Skin.dangerOn(context))),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, Gap.m),
              // Side by side when they fit; on a narrow screen or with a
              // large font, the main button goes under, to the right.
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                overflowSpacing: Gap.s,
                children: [
                  if (widget.takeAnother != null)
                    TextButton.icon(
                      onPressed: _taking ? null : () => unawaited(_another()),
                      icon: const Icon(Icons.photo_camera_outlined, size: 20),
                      label: const Text('Take another'),
                    )
                  else
                    const SizedBox.shrink(),
                  FilledButton.icon(
                    onPressed: named && n > 0 && !_taking ? _done : null,
                    icon: const Icon(Icons.menu_book_rounded, size: 20),
                    label: const Text('Make the book'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (widget.takeAnother == null) return sheet;
    return PopScope<PicturesBook>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: sheet,
    );
  }
}

/// One page in the sheet: its picture, small, its number and file name, a
/// handle to drag it by (or a hold anywhere on it) and a button to take it
/// out.
class _PageRow extends StatelessWidget {
  const _PageRow({super.key, required this.picture, required this.index, required this.onRemove});

  final PickedFile picture;
  final int index;

  /// Null for a book's only page.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => ReorderableDelayedDragStartListener(
        index: index,
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: Padding(
                padding: const EdgeInsets.all(Gap.s),
                child: Icon(Icons.drag_indicator_rounded, color: Skin.inkFaintOn(context)),
              ),
            ),
            _Thumb(path: picture.path),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Page ${index + 1}', style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
                  Text(picture.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Skin.meta(context)),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Take out page ${index + 1}',
              icon: const Icon(Icons.close_rounded),
              color: Skin.inkSoftOn(context),
              onPressed: onRemove,
            ),
          ],
        ),
      );
}

/// A page's picture, decoded only as large as it is shown (a 12 MP photo
/// as a few thousand pixels), and only once its row is on the screen.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.path});

  final String path;

  static const _width = 44.0;
  static const _height = 58.0;

  @override
  Widget build(BuildContext context) {
    final blank = DecoratedBox(
      decoration: BoxDecoration(color: Skin.inkOn(context).withValues(alpha: 0.06)),
      child: Icon(Icons.image_outlined, size: 20, color: Skin.inkFaintOn(context)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: _width,
        height: _height,
        child: Image.file(
          File(path),
          cacheWidth: (_width * MediaQuery.devicePixelRatioOf(context)).round(),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
          frameBuilder: fadeInOver(blank),
          // One Flutter cannot draw (a HEIC photo on an older phone) still
          // has its row, to move or take out.
          errorBuilder: (_, __, ___) => blank,
        ),
      ),
    );
  }
}
