import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/dictionary/dictionaries.dart';
import 'package:tomevoice_spike/dictionary/dictionary_import.dart';
import 'package:tomevoice_spike/dictionary/dictionary_worker.dart';
import 'package:tomevoice_spike/dictionary/entry_text.dart';
import 'package:tomevoice_spike/dictionary/stardict.dart';

import 'stardict_fixture.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('stardict'));
  tearDown(() {
    Dictionaries.instance.reset();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  final english = [
    plain('apple', 'A round fruit.'),
    plain('bake', 'To cook in an oven.'),
    plain('cat', 'A small furry animal.'),
    plain('Polish', 'Of Poland.'),
    plain('polish', 'To make shiny.'),
    plain('run', 'To move fast on foot.'),
    plain('stop', 'To cease moving.'),
    plain('study', 'To learn.'),
    plain('happy', 'Glad.'),
    plain('electricity', 'A form of energy.'),
    plain('électrique', 'Electric, in French.'),
    plain('জল', 'Water.'),
  ];

  /// The dictionary [files] wrote, as an import keeps it, opened.
  Future<StarDict> openFiles(Map<String, String> files, {String into = 'kept'}) async {
    final dir = Directory('${tmp.path}/$into')..createSync();
    File(files['ifo']!).copySync('${dir.path}/dict.ifo');
    File(files['idx']!).copySync('${dir.path}/dict.idx');
    if (files['dict'] != null) File(files['dict']!).copySync('${dir.path}/dict.dict');
    if (files['dict.dz'] != null) File(files['dict.dz']!).copySync('${dir.path}/dict.dict.dz');
    if (files['syn'] != null) File(files['syn']!).copySync('${dir.path}/dict.syn');
    return StarDict.open(dir.path);
  }

  Future<List<String>> words(StarDict d, String word) async => [
        for (final f in findEntries(d, word)) (await d.entry(f.entry)).word,
      ];

  test('the .ifo says what the dictionary is', () {
    final info = StarDictInfo.parse("StarDict's dict ifo file\nversion=2.4.2\nbookname=English–Bengali\n"
        'wordcount=12\nsynwordcount=3\nidxfilesize=200\nsametypesequence=tm\nauthor=Someone\n');
    expect(info.name, 'English–Bengali');
    expect(info.wordCount, 12);
    expect(info.synWordCount, 3);
    expect(info.offsetBits, 32);
    expect(info.sameTypeSequence, 'tm');
    expect(() => StarDictInfo.parse('bookname=x'), throwsFormatException);
  });

  test('a word is found whatever its capitals, the one written so first', () async {
    final d = await openFiles(writeStarDict(tmp, 'en', english));
    expect(await words(d, 'Apple'), ['apple']);
    expect(await words(d, 'CAT'), ['cat']);
    expect(await words(d, 'Polish'), ['Polish', 'polish']);
    expect(await words(d, 'polish'), ['polish', 'Polish']);
    // Not English, and still found.
    expect(await words(d, 'জল'), ['জল']);
    expect(await words(d, 'électrique'), ['électrique']);
    final e = await d.entry(findEntries(d, 'cat').single.entry);
    expect(e.fields.single.type, 'm');
    expect(e.fields.single.text, 'A small furry animal.');
  });

  test('Bengali and Hindi vowel signs are part of the word', () async {
    final d = await openFiles(writeStarDict(tmp, 'bn', [
      plain('পান', 'betel leaf'),
      plain('পানি', 'water (Bengali)'),
      plain('पान', 'betel leaf (Hindi)'),
      plain('पानी', 'water (Hindi)'),
    ]));
    expect(lookupForms('“পানি,”').asWritten, ['পানি']);
    expect(lookupForms('पानी।').asWritten, ['पानी']);
    expect(await words(d, '“পানি,”'), ['পানি']);
    expect(await words(d, 'पानी'), ['पानी']);
    expect(await words(d, 'পান'), ['পান']);
    for (final w in ['পানি', 'पानी']) {
      expect(findEntries(d, w).single.close, isFalse);
    }
  });

  test('a word as met in a sentence finds where it comes from', () async {
    final d = await openFiles(writeStarDict(tmp, 'en', english));
    expect(await words(d, '“Running,”'), ['run']);
    expect(await words(d, 'apples'), ['apple']);
    expect(await words(d, 'Cats.'), ['cat']);
    expect(await words(d, 'studied'), ['study']);
    expect(await words(d, 'studies'), ['study']);
    expect(await words(d, 'baked'), ['bake']);
    expect(await words(d, 'baking'), ['bake']);
    expect(await words(d, 'stopped'), ['stop']);
    expect(await words(d, 'happily'), ['happy']);
    expect(await words(d, "cat's"), ['cat']);
    expect(lookupForms('...').asWritten, isEmpty);
  });

  test('then another word the dictionary has for it (.syn), then words that start the same', () async {
    final d = await openFiles(writeStarDict(tmp, 'en', english, synonyms: {'ran': 'run', 'Ran': 'run', 'poppet': 'cat'}));
    expect(d.synonyms!.length, 3);
    expect(await words(d, 'ran'), ['run']);
    expect(await words(d, 'Poppet'), ['cat']);
    // Not in it: the nearest, marked so.
    final near = findEntries(d, 'electrician');
    expect(near, isNotEmpty);
    expect(near.every((f) => f.close), isTrue);
    expect((await d.entry(near.first.entry)).word, 'electricity');
    expect(findEntries(d, 'zebra'), isEmpty);
  });

  test('an .idx not sorted as it should be is still searched right', () async {
    final d = await openFiles(writeStarDict(tmp, 'en', english.reversed.toList(), sorted: false));
    expect(await words(d, 'apple'), ['apple']);
    expect(await words(d, 'run'), ['run']);
    expect(await words(d, 'জল'), ['জল']);
  });

  test('64-bit offsets', () async {
    final d = await openFiles(writeStarDict(tmp, 'en', english, offsets64: true));
    expect(d.info.offsetBits, 64);
    expect(await words(d, 'stop'), ['stop']);
    expect((await d.entry(findEntries(d, 'stop').single.entry)).fields.single.text, 'To cease moving.');
  });

  for (final stored in [false, true]) {
    test('a dictzip (${stored ? 'stored' : 'deflated'} chunks) is read a chunk at a time, across chunks, as the plain .dict reads',
        () async {
      final long = [
        for (var i = 0; i < 60; i++) plain('word$i', 'Meaning number $i, ${'long ' * (i % 7)}enough to cross a chunk.'),
      ];
      final plainDict = await openFiles(writeStarDict(Directory('${tmp.path}/a'), 'w', long), into: 'plain');
      final files = writeStarDict(Directory('${tmp.path}/b'), 'w', long, dictzip: true, chunk: 50, storedChunks: stored);
      // The fixture is a whole gzip too, as a dictzip is.
      final dz = File(files['dict.dz']!).readAsBytesSync();
      final z = Dictzip.parseHeader(dz, dz.length)!;
      expect(z.chunkLength, 50);
      final whole = const GZipDecoder().decodeBytes(dz);
      expect(whole.length, greaterThan(50 * 10));
      if (!stored) {
        // Really deflated: a chunk of repeated words packs smaller than it is.
        final sizes = [for (var c = 0; c < z.chunkCount; c++) z.offsets[c + 1] - z.offsets[c]];
        expect(sizes.where((n) => n < 50), isNotEmpty);
      }
      final zipped = await openFiles(files, into: 'zipped');
      for (var i = 0; i < long.length; i++) {
        final a = await plainDict.entry(i), b = await zipped.entry(i);
        expect(b.word, a.word);
        expect(b.fields.single.text, a.fields.single.text);
      }
    });
  }

  test('sizes in the files are not trusted', () async {
    // An entry the .idx says is 4 GB long: read to the end of the .dict,
    // never a buffer of that size; one that starts past the end throws.
    final files = writeStarDict(Directory('${tmp.path}/a'), 'w', [plain('a', 'first'), plain('b', 'last')]);
    final idx = File(files['idx']!).readAsBytesSync();
    // "b": its size, the last four bytes.
    ByteData.sublistView(idx).setUint32(idx.length - 4, 0xFFFFFFF0);
    File(files['idx']!).writeAsBytesSync(idx);
    final d = await openFiles(files, into: 'huge');
    expect((await d.entry(1)).fields.single.text, 'last');
    // "a": its offset (after "a" and its zero), past the end.
    ByteData.sublistView(idx).setUint32(2, 1 << 30);
    File('${tmp.path}/huge/dict.idx').writeAsBytesSync(idx);
    final moved = await StarDict.open('${tmp.path}/huge');
    await expectLater(moved.entry(0), throwsFormatException);

    // A dictzip whose header says longer chunks than they are: a middle
    // chunk inflates short, and that is an error, not a wrong entry.
    final long = [for (var i = 0; i < 30; i++) plain('word$i', 'Meaning number $i, long enough.')];
    final lying = writeStarDict(Directory('${tmp.path}/lie'), 'w', long, dictzip: true, chunk: 40);
    final plainBytes = File(writeStarDict(Directory('${tmp.path}/lie-plain'), 'w', long)['dict']!).readAsBytesSync();
    File(lying['dict.dz']!).writeAsBytesSync(makeDictzip(plainBytes, 40, claimedChunk: 50));
    final bad = await openFiles(lying, into: 'lying');
    await expectLater(bad.entry(0), throwsFormatException);
  });

  test('sametypesequence, and fields that name their own kind', () {
    final tm = parseEntry(Uint8List.fromList([...utf8.encode('ˈæp.əl'), 0, ...utf8.encode('A fruit.')]), 'tm');
    expect(tm.map((f) => f.type), ['t', 'm']);
    expect(tm.last.text, 'A fruit.');
    expect(entryRuns(tm).first.text, '/ˈæp.əl/');
    expect(entryRuns(tm).first.quiet, isTrue);

    // m, then a sound (W, with its size), then h: the sound is passed over.
    final own = parseEntry(
      Uint8List.fromList([
        0x6D, ...utf8.encode('plain'), 0, //
        0x57, 0, 0, 0, 3, 1, 2, 3, //
        0x68, ...utf8.encode('<b>bold</b>'), 0,
      ]),
      null,
    );
    expect(own.map((f) => f.type), ['m', 'h']);
    expect(entryPlainText(own), 'plain\n\nbold');
    expect(entryRuns(own).last.bold, isTrue);
  });

  test('HTML, Pango and XDXF are laid out as text', () {
    final html = markupRuns('<p>One &amp; <i>two</i></p><br><ol><li>first</li><li>second</li></ol><script>x()</script>', html: true);
    expect(html.map((r) => r.text).join(), 'One & two\n\n1. first\n2. second');
    expect(html.firstWhere((r) => r.text == 'two').italic, isTrue);
    final x = markupRuns('<k>cat</k>\n<tr>kæt</tr> <abr>n.</abr> a small animal\n<ex>the cat sat</ex>', html: false, xdxf: true);
    final text = x.map((r) => r.text).join();
    expect(text, '[kæt] n. a small animal\nthe cat sat');
    expect(x.firstWhere((r) => r.text.contains('the cat sat')).italic, isTrue);
    // A Pango span ends in a bare </span>: what it began ends there.
    final pango = markupRuns('<span weight="bold">bold</span> plain <span style="italic">tilted <b>both</b></span> after', html: false);
    String look(String t) => pango.firstWhere((r) => r.text.contains(t)).toString();
    expect(look('bold'), '*bold');
    expect(look('plain'), ' plain ');
    expect(look('tilted'), '_tilted ');
    expect(look('both'), '*_both');
    expect(look('after'), ' after');
    expect(markupRuns('<span style="font-weight: bold">x</span>y', html: true).map((r) => r.toString()), ['*x', 'y']);
    // An end with no start, and a start with no end, harm nothing.
    expect(markupRuns('</i>a<b>b', html: true).map((r) => r.toString()), ['a', '*b']);
    expect(decodeEntities('&#2460;&#x99C; &lt;&nbsp;'), 'জজ <${String.fromCharCode(0xA0)}');
  });

  group('taken in', () {
    Map<String, List<int>> filesOf(Map<String, String> paths, String folder) => {
          for (final e in paths.entries) '$folder${File(e.value).uri.pathSegments.last}': File(e.value).readAsBytesSync(),
        };

    Archive archiveOf(Map<String, List<int>> files) {
      final a = Archive();
      for (final e in files.entries) {
        a.add(ArchiveFile.bytes(e.key, e.value));
      }
      return a;
    }

    test('from a .zip, a .tar.gz, a .tar.bz2 and a .tar.xz, and from files picked together', () async {
      final src = Directory('${tmp.path}/src');
      final en = writeStarDict(Directory('${src.path}/en'), 'en', english, name: 'English', dictzip: true, chunk: 40);
      final bn = writeStarDict(Directory('${src.path}/bn'), 'en-bn', [plain('water', 'জল'), plain('cat', 'বিড়াল')], name: 'English–Bengali');
      final fr = writeStarDict(Directory('${src.path}/fr'), 'fr', [plain('chat', 'cat')], name: 'Français', synonyms: {'chats': 'chat'});
      final zip = File('${src.path}/en.zip')..writeAsBytesSync(ZipEncoder().encode(archiveOf(filesOf(en, 'stardict-en/'))));
      final tgz = File('${src.path}/bn.tar.gz')..writeAsBytesSync(gzip.encode(TarEncoder().encode(archiveOf(filesOf(bn, 'en-bn-2.4.2/')))));
      final tbz = File('${src.path}/fr.tar.bz2')..writeAsBytesSync(BZip2Encoder().encode(TarEncoder().encode(archiveOf(filesOf(fr, '')))));
      final hi = writeStarDict(Directory('${src.path}/hi'), 'en-hi', [plain('water', 'पानी')], name: 'English–Hindi', dictzip: true, chunk: 30);
      final txz = File('${src.path}/hi.tar.xz')..writeAsBytesSync(XZEncoder().encode(TarEncoder().encode(archiveOf(filesOf(hi, 'en-hi/')))));
      final into = '${tmp.path}/library/dictionaries';
      final r = await importDictionaries([
        (path: zip.path, name: 'en.zip'),
        (path: tgz.path, name: 'bn.tar.gz'),
        (path: tbz.path, name: 'fr.tar.bz2'),
        (path: txz.path, name: 'hi.tar.xz'),
      ], into);
      expect(r.problems, isEmpty);
      expect(r.added.map((d) => d.name), ['English', 'English–Bengali', 'Français', 'English–Hindi']);
      expect(File('$into/${r.added[3].id}/dict.dict.dz').existsSync(), isTrue);
      expect(r.added.first.words, english.length);
      // The dictzip stays packed; the others are plain.
      expect(File('$into/${r.added[0].id}/dict.dict.dz').existsSync(), isTrue);
      expect(File('$into/${r.added[1].id}/dict.dict').existsSync(), isTrue);
      expect(File('$into/${r.added[2].id}/dict.syn').existsSync(), isTrue);
      // Nothing of the work left.
      expect(Directory(into).listSync().map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last).where((n) => n.startsWith('.')), isEmpty);

      // Picked loose: a gzipped word list, and a .dict.dz that is a plain
      // gzip (not a dictzip), unpacked as it comes in.
      final loose = writeStarDict(Directory('${src.path}/loose'), 'loose', [plain('one', 'Uno.')], name: 'Loose');
      File('${loose['idx']}.gz').writeAsBytesSync(gzip.encode(File(loose['idx']!).readAsBytesSync()));
      File('${loose['dict']}.dz').writeAsBytesSync(gzip.encode(File(loose['dict']!).readAsBytesSync()));
      final r2 = await importDictionaries([
        (path: loose['ifo']!, name: 'loose.ifo'),
        (path: '${loose['idx']}.gz', name: 'loose.idx.gz'),
        (path: '${loose['dict']}.dz', name: 'loose.dict.dz'),
        (path: zip.path, name: 'notes.txt'),
        (path: bn['ifo']!, name: 'lonely.ifo'),
      ], into);
      expect(r2.added.single.name, 'Loose');
      expect(File('$into/${r2.added.single.id}/dict.dict').existsSync(), isTrue);
      expect(File('$into/${r2.added.single.id}/dict.idx').existsSync(), isTrue);
      expect(r2.problems, hasLength(2));
      expect(r2.problems.join(' '), contains('"notes.txt" is not part of a StarDict dictionary'));
      expect(r2.problems.join(' '), contains('lacks its .idx and .dict or .dict.dz'));
    });

    test('listed, turned off, moved and removed; each looked in, in order', () async {
      final root = Directory('${tmp.path}/library')..createSync();
      final src = Directory('${tmp.path}/src');
      final en = writeStarDict(Directory('${src.path}/en'), 'en', english, name: 'English', synonyms: {'ran': 'run'});
      final bn = writeStarDict(Directory('${src.path}/bn'), 'en-bn', [plain('run', 'দৌড়ানো'), plain('cat', 'বিড়াল')], name: 'English–Bengali');
      final ds = Dictionaries.instance;
      // As the picker hands them over: copies, which an import moves.
      var picks = 0;
      List<({String path, String name})> pick(Iterable<String> paths) {
        final slot = Directory('${tmp.path}/incoming/${picks++}')..createSync(recursive: true);
        return [
          for (final p in paths)
            (path: File(p).copySync('${slot.path}/${File(p).uri.pathSegments.last}').path, name: File(p).uri.pathSegments.last),
        ];
      }

      await ds.attach(root);
      // My words is always there, first; with no words, nothing to look in.
      expect(ds.all.map((d) => d.name), ['My words']);
      expect(ds.hasAny, isFalse);
      expect(ds.state, DictionaryState.none);
      expect(await ds.lookUp('run'), isEmpty);

      final r = await ds.add(pick([...en.values, ...bn.values]));
      expect(r.problems, isEmpty);
      expect(ds.all.map((d) => d.name), ['My words', 'English', 'English–Bengali']);

      var hits = await ds.lookUp('running');
      expect([for (final h in hits) '${h.dictionary}: ${h.headword}'], ['English: run', 'English–Bengali: run']);
      expect(entryPlainText(hits.last.fields), 'দৌড়ানো');
      // Through the English one's synonyms; the Bengali one has no "ran".
      hits = await ds.lookUp('ran');
      expect(hits.first.headword, 'run');

      // The Bengali one to the top, over My words.
      await ds.move(2, 0);
      expect((await ds.lookUp('cat')).map((h) => h.dictionary), ['English–Bengali', 'English']);
      await ds.setEnabled(ds.all.first.id, false);
      expect((await ds.lookUp('cat')).map((h) => h.dictionary), ['English']);

      // Read again as at the next start: the order and the switch kept.
      await ds.attach(root);
      expect(ds.all.map((d) => '${d.name} ${d.enabled}'), ['English–Bengali false', 'My words true', 'English true']);

      // The same one again is not added twice.
      final again = await ds.add(pick(en.values));
      expect(again.added, isEmpty);
      expect(again.problems.single, contains('already here'));
      expect(ds.all, hasLength(3));

      // A restore on another phone: listed, not there; added again, it
      // takes its place.
      final englishId = ds.all.last.id;
      Directory('${root.path}/dictionaries/$englishId').deleteSync(recursive: true);
      await ds.attach(root);
      expect(ds.all.last.present, isFalse);
      expect(ds.enabled.map((d) => d.name), isEmpty);
      // The Bengali one is here but off; the English one is not here.
      expect(ds.state, DictionaryState.allOff);
      final back = await ds.add(pick(en.values));
      expect(back.added, hasLength(1));
      expect(ds.all.map((d) => '${d.name} ${d.present}'), ['English–Bengali true', 'My words true', 'English true']);

      await ds.remove(ds.all.first.id);
      // My words is never removed.
      await ds.remove(MyWords.id);
      expect(ds.all.map((d) => d.name), ['My words', 'English']);
      expect(Directory('${root.path}/dictionaries').listSync(), hasLength(1));
      expect(ds.state, DictionaryState.ready);
      // Only listed, none here: as after a restore on a new phone.
      Directory('${root.path}/dictionaries').deleteSync(recursive: true);
      await ds.attach(root);
      expect(ds.state, DictionaryState.notHere);
      expect(await ds.lookUp('cat'), isEmpty);
    });
  });

  test('the worker isolate looks up whole, lets go when stopped, and starts again', () async {
    final into = '${tmp.path}/dictionaries';
    final src = writeStarDict(Directory('${tmp.path}/src'), 'hi', [plain('water', 'पानी')], dictzip: true, chunk: 20);
    final r = await importDictionaries([for (final e in src.entries) (path: e.value, name: File(e.value).uri.pathSegments.last)], into);
    final dir = '$into/${r.added.single.id}';
    final w = DictionaryWorker();
    addTearDown(w.stop);
    final hits = await w.lookUp([dir], 'Waters.');
    expect([for (final h in hits) '${h.headword}: ${entryPlainText(h.fields)}'], ['water: पानी']);
    w.stop();
    expect(w.running, isFalse);
    expect(await w.lookUp([dir], 'water'), hasLength(1));
    // Stopped while a look-up waits: it is answered with nothing, never left hanging.
    final waiting = w.lookUp([dir], 'water');
    w.stop();
    expect(await waiting, isEmpty);
  });

  test('a 100,000-word dictionary opens quickly (CI-only timing guard)', () async {
    // Made in order already (plain ASCII: StarDict's order is the strings'),
    // as sorting them here would take longer than the test.
    final names = [for (var i = 0; i < 100000; i++) 'word${i.toRadixString(36)}x']..sort();
    final entries = [for (final w in names) plain(w, 'm${int.parse(w.substring(4, w.length - 1), radix: 36)}')];
    final files = writeStarDict(tmp, 'big', entries, dictzip: true, chunk: 32000, sorted: false);
    final dir = Directory('${tmp.path}/kept')..createSync();
    File(files['ifo']!).copySync('${dir.path}/dict.ifo');
    File(files['idx']!).copySync('${dir.path}/dict.idx');
    File(files['dict.dz']!).copySync('${dir.path}/dict.dict.dz');
    final watch = Stopwatch()..start();
    final d = await StarDict.open(dir.path);
    final opened = watch.elapsedMilliseconds;
    expect(d.index.length, 100000);
    final hit = findEntries(d, 'word${77777.toRadixString(36)}x');
    expect((await d.entry(hit.single.entry)).fields.single.text, 'm77777');
    // A guard on CI's machine only, loose so it never flakes (about 30 ms on
    // a laptop): it catches a slip back to slow opening (strings for every
    // word, a sort each time), not a slow phone's time, which is not measured here.
    expect(opened, lessThan(2000), reason: 'opened in $opened ms');
  });
}
