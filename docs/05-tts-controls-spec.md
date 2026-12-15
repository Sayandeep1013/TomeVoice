# 05 — TTS Controls Spec

The complete control surface as first specified (2026-09-01). For each control: range,
default, where it is applied, and what happens on engines that cannot do it natively.
Where the app as of 2.12.0 (3 December 2026) differs, an **As built** note says how (2.12.0 changed no voice control; it added a player for
audiobooks the reader has, §5.8); a
control the note does not mention was not built. The values the app uses are in `PipelineSettings`
(`packages/tomevoice_audio/lib/src/types.dart`), `SpeechPreset` (`tomevoice_audio.dart`)
and the listening sheet (`app/lib/listen_sheet.dart`).

Legend for **Applied at**:
`E` = engine-native · `D` = our DSP pipeline · `T` = text layer (before synthesis) ·
`S` = scheduler (between sentences)

---

## 5.1 Speed

| | |
|---|---|
| Range | 0.25x – 4.0x, continuous |
| Default | 1.0x |
| Applied at | `E` inside the engine's good range, `D` outside it |
| Presets | 0.75, 1.0, 1.25, 1.5, 2.0, 3.0 |

Speed is deliberately hybrid, because the two mechanisms fail in opposite directions.

**Engine-native rate** is a real duration change — a VITS/StyleTTS2 duration predictor
producing genuinely faster speech, or a concatenative engine selecting different units.
It sounds natural but degrades outside a band: system engines get robotic past ~2x, and
neural models drift out of their training distribution.

**DSP time-stretching** (WSOLA, pitch-preserving) works at any factor but introduces
transient smearing on plosives, most audible in the 0.5x–0.7x range and above ~2.5x.

Policy: apply natively within `capabilities.rateRange` and hand the remainder to DSP.
At 3.0x with an engine good to 2.0x, the engine does 2.0x and DSP does the residual
1.5x. A "prefer natural / prefer smooth" toggle in advanced settings lets the user shift
the crossover if they disagree with our judgement on their device's voices.

**Per-book speed memory.** Speed is stored per book, not globally — people read fiction
at 1.0x and skim reports at 2.5x. A global default seeds new books.

**As built (2.11.0).** 0.5x to 3.0x in steps of 0.05, with presets 0.75, 1, 1.25, 1.5 and
2 (`speedPresets`); a speed between them (1.35) shows lit in its place in the row (2.6.0),
and the media card's speed button steps through the presets. There is no "prefer natural
/ prefer smooth" toggle. The speed is global unless the reader gives a book a speed of its
own (1.3.0).

Speed is **the voice's own rate where it has one** (`setSpeechRate` for the phone's voices,
the model's `speed` for natural ones), never resampling: the first spike wired the
resampling stub to the speed slider, and at 2.0x the voice went up nearly an octave (median
pitch 226 Hz at 1.0x, 444 Hz at 2.0x). WSOLA, which keeps the pitch, is used in three places
only:

- **A book's own recorded narration**, which has no rate to set.
- **Voices on the reader's own key** (ElevenLabs, OpenAI, Google, Azure; 2.9.0): each
  sentence is made once at 1x and kept, and any other speed is stretched from it on the
  phone, so a speed change costs nothing more
  ([04 §4.11](04-tts-engine-contract.md#411-voices-on-the-readers-own-key)).
- **A change of speed while a natural voice reads** (2.8.0): what it has already made is
  stretched to the new speed, so the change is heard at once, while the voice makes what
  follows at the new speed itself. A jump outside 0.6 to 1.7 times the old speed (3x to
  1x is a third) is made again instead, as stretched speech smears that far. The sentence being made at the moment
  of the change is kept and stretched when it comes (2.9.2)
  ([04 §4.10](04-tts-engine-contract.md#410-keeping-a-natural-voice-ahead)).

A change of speed, voice or pauses is made audible once the changes stop coming (300 ms
after the last tap), and one made while paused is heard when reading resumes
(`PlaybackScheduler.remake`).

---

## 5.2 Pitch

| | |
|---|---|
| Range | −12 to +12 semitones |
| Default | 0 |
| Applied at | `E` on system engines, `D` on all neural engines |

Exposed in **semitones**, not the meaningless 0.5–2.0 multiplier that platform APIs use.
Semitones are perceptually linear, which a multiplier is not.

**As built (2026-10-27): pitch is each voice's own** (`ListeningPrefs.pitchByVoice`), not
one setting shared by every voice. Measured on the phone (logcat, Google TTS): any
`setPitch` other than 1.0 makes Google dispatch to the voice's older `lstm-embedded` model
instead of `seanet-embedded`, the same voice from the same downloaded pack sounding
rougher; speech rate does not. A pitch set for one voice therefore must not follow the
reader to the next, and on a Google voice the slider says what a pitch away from 0 costs.
Only the phone's own voices take a pitch (`takesPitch`, `listen_sheet.dart`). Natural
voices take none (no DSP shift is built), and nor do voices on the reader's own key
(ElevenLabs and cloud voices): no pitch is sent to the service and none is applied on the
phone. For all of these Fine-tune has no slider and says the voice speaks at its own
pitch. Until 2.11.0 the own-key voices still showed a slider that did nothing.

Neural models expose no pitch parameter at all, so pitch there is a **formant-preserving
pitch shift** in DSP. Naive resampling would work but makes voices sound like chipmunks
or giants; preserving formants keeps the timbre and just moves the pitch, which is what
users actually want. Shift beyond about ±6 semitones is audible as processing on any
algorithm — the UI marks that region.

**Licence note, resolved 2026-09-01.** This used to be an open audit item: Rubber Band,
the obvious library, is GPL/commercial dual-licensed and would have needed a paid licence
or a hand-written replacement. [ADR-014](10-decisions-adr.md#adr-014) adopted GPL-3.0, so
GPL stretchers are now available to us. Choosing and tuning one is ordinary engineering
work in Phase 3 — see [C-14](09-challenges-and-solutions.md#c-14).

---

## 5.3 Word separation (word gap)

**The headline feature, and the one nothing else does properly.**

| | |
|---|---|
| Range | 0 – 500 ms, 5 ms steps |
| Default | 0 ms |
| Applied at | `D` — always, on every engine |

No mainstream TTS API exposes inter-word spacing. Android's `TextToSpeech` has no such
setting; neither does Windows `SpeechSynthesizer`; neither do Piper or Kokoro. It exists
in eSpeak's command line (`-g`) and essentially nowhere else.

We implement it by **owning the PCM**. Given `wordTimings` from Contract B, insert *N*
milliseconds of silence at every word boundary inside the sentence buffer.

```
raw:      [The][quick][brown][fox]
          |---|-----|------|-----|

+120ms:   [The]...[quick]...[brown]...[fox]
          |---|===|-----|===|------|===|-----|
```

Implementation requirements:

1. **Insert after time-stretching**, never before, or the gaps get scaled by the speed
   setting and a 120 ms gap becomes 60 ms at 2x.
2. **Cross-fade the boundaries** (3–5 ms) rather than splicing silence in hard, or every
   gap gets a click.
3. **Do not insert inside a word.** With `estimated` timings the boundary can land
   mid-phoneme; snap to the nearest zero-crossing in a low-energy region within a small
   search window.
4. **Remap the timings** so highlighting still lands on the right word afterwards.

Why the alternatives were rejected:

- *SSML `<break time="120ms"/>` between every word* — only works where SSML is honoured
  (not on Piper or Kokoro at all), makes each word its own prosodic unit so the sentence
  loses all intonation, and on Android breaks the `onRangeStart` offsets by changing the
  string being indexed.
- *Synthesise each word separately* — exact, but destroys prosody and is many times
  slower. Kept only as the implementation of the extreme accessibility preset (§5.11).

**Presets.** `Off (0)`, `Subtle (60 ms)`, `Clear (120 ms)`, `Learning (250 ms)`,
`Maximum (400 ms)`.

**As built (1.4.0).** "Space between words" in Fine-tune, 0 to 500 ms, on every voice,
cloud voices included (`WordGapStage`): the boundary snapped within 5 ms to the quietest
frame, a 4 ms fade out and in, and the timings remapped. There is no row of word-gap
presets; the style presets set it (Study 60 ms, Dyslexia 150 ms, Learning 250 ms).
Per-word synthesis was not built. Measured on the phone's audio in the spike (2026-09-02,
Google's TTS): a 120 ms gap measured 115 to 125 ms at every boundary, at 1.0x and at 2.0x,
and the splices were smoother than the speech around them ([13
§13.13](13-testing-and-qa.md#1313-the-audio-spike)). Since 2.6.0 the gap shrinks above 1x
with the pauses, unless the reader turns that off (§5.4). One exception to requirement 1:
when a change of speed is bridged by stretching a natural voice's sentences already made
(§5.1), their word gaps and punctuation pauses are stretched with the speech; only the
silence after each sentence is set afresh. It lasts only for those few sentences: the
voice makes the ones after with the gaps put in after.

---

## 5.4 Pause shaping

Separate, independently adjustable pauses. Applied at `D` (within a sentence) and `S`
(between units).

| Control | Range | Default | Notes |
|---|---|---|---|
| Comma pause | 0 – 800 ms | 150 ms | also `;` `:` and dashes, each with a multiplier |
| Clause pause | 0 – 800 ms | 100 ms | parentheses, em-dash asides |
| Sentence pause | 0 – 2000 ms | 350 ms | after `.` `!` `?` |
| Paragraph pause | 0 – 3000 ms | 700 ms | between blocks |
| Heading pause | 0 – 4000 ms | 1000 ms | before and after headings |
| Section/chapter pause | 0 – 5000 ms | 1500 ms | plus optional chime |
| Quote pause | 0 – 500 ms | 0 ms | entering/leaving quoted speech |

**One engine can do some of this natively.** Windows `SpeechSynthesizerOptions` exposes
`PunctuationSilence` and `AppendedSilence` (Windows 10 1803+), which set punctuation and
trailing silence inside the synthesiser. We still apply pauses in our own pipeline so
behaviour is identical across engines, but these are worth benchmarking against the DSP
path on Windows — native insertion may sound more natural than spliced silence.

Pauses are specified in absolute milliseconds and are **not** scaled by the speed
setting by default, because at 2.5x an auto-scaled sentence pause vanishes and the text
becomes an undifferentiated stream. A "scale pauses with speed" toggle exists for users
who prefer the opposite.

Sentence and paragraph pauses are inserted by the **scheduler** as silent frames between
buffers, not baked into either sentence, so changing them takes effect immediately
without re-synthesis.

**As built (2.11.0).** Fine-tune has three pause sliders: commas (0 to 800 ms, default 150),
between sentences (0 to 2,000 ms, default 350) and between paragraphs (0 to 3,000 ms,
default 700). Clause (100), colon (200), dash (180) and ellipsis (300) pauses exist in
`PunctuationPauses` and are set by the style presets, not by sliders. Between chapters the
pause is the paragraph pause plus 400 ms; a heading is a paragraph of its own. There is no
chime and no quote pause in use. The pause after each sentence is chosen by the scheduler
(`pauseAfter`, `listening_session.dart`) and appended as silence when the sentence's PCM is
encoded.

What changed since 1.4.0:

- **Natural voices pause once** (1.5.0). With a natural voice a punctuation pause is how
  long the silence is in all, the voice's own pause included, not that much more
  (`PunctuationPauses.topUp`, set for `neural:` voices in `prefs.dart`): before, a comma
  paused twice. The phone's voices and the voices on the reader's own key still get the
  pause on top of their own.
- **Ellipses and dashes read as people do** (1.5.0). "I... I don't know" is one sentence,
  not "I..." rushed on its own, and ". . ." is one mark; "well-known" has no pause in it, a
  dash set apart by spaces has one.
- **"Shorter pauses when faster"** (2.6.0, Fine-tune, on by default,
  `PipelineSettings.pausesFollowSpeed`). Above 1x the silences we put in (word gap,
  punctuation, sentence and paragraph pauses) shrink by the square root of the speed
  (`pauseScaleAt`, `scheduler.dart`): 82% at 1.5x, 71% at 2x, 58% at 3x. Kept fixed, the
  350 ms between sentences was heard as the reader lagging at 2x and over; scaled fully, it
  vanished at 2.5x, the reason the default above was "not scaled". Below 1x nothing
  changes. This is the "scale pauses with speed" toggle of the first design, with a gentler
  curve and on by default.

---

## 5.5 Volume, gain and loudness

| Control | Range | Default | Applied at |
|---|---|---|---|
| Master volume | 0 – 100% | 100% | `D` (plus OS volume) |
| Per-voice gain trim | −12 to +12 dB | 0 dB | `D` |
| Loudness normalisation | on/off, target −16 LUFS | on | `D` |
| Dynamic range compression | off / light / strong | light | `D` |

Loudness normalisation is not a luxury. Open TTS models are trained on different corpora
and differ by more than 10 dB in output level; without normalisation, switching from a
quiet Piper voice to a loud Kokoro voice at night is a genuinely unpleasant experience.
We measure integrated loudness per sentence with a short look-back window and apply
smoothed gain, with a limiter to catch peaks.

Compression helps enormously for listening in a car or on a noisy train, which is a
primary use case.

**As built (1.4.0, unchanged in 2.11.0).** Volume (0 to 1) and "Even out loudness" (on by
default) are in Fine-tune. Levelling measures each sentence and moves half way from the
last sentence's gain toward its own, so the level drifts with the voice rather than
jumping, with a limiter behind it (`GainStage`). Compression is light by default and
strong in the Night preset; the per-voice trim is used only by Night (−6 dB). Neither has
a control of its own.

---

## 5.6 Pronunciation control

**Pronunciation dictionary.** Three scopes, each overriding the one below: per-book,
per-language, global.

| Field | Meaning |
|---|---|
| Match | literal string, whole word, or regex |
| Case sensitive | bool |
| Replacement | plain text substitution, or |
| Phonemes | IPA / engine phoneme string, where the engine supports it |
| Scope | book / language / global |

Plain-text replacement works on every engine and is what most users need
("Hermione" -> "Her-my-oh-nee", "SQL" -> "sequel", "GIF" -> whichever side of that
argument you are on). Phoneme override is more precise but engine-dependent, so the UI
offers it as an advanced field with a live preview button.

**Fast capture.** Long-press a word in the reader -> "Fix pronunciation" -> type the
respelling -> preview -> save. Adding an entry mid-chapter flushes the lookahead buffer
from the next sentence so the fix is heard immediately.

**Import/export** as a plain file, so a book club or a class can share a dictionary for
a specific book.

**Acronym handling.** A global policy (spell out / say as word / auto by heuristic) plus
per-entry overrides. The heuristic: all-caps tokens without vowels are spelled out;
pronounceable ones (NASA, NATO) are said as words; anything ambiguous defers to the
dictionary.

**As built (2.11.0): "say this as that"** (`reading_rules.dart`). A rule is a word, matched
whole as written but in any case (`_patternOf`: no letter or digit may touch it on either
side), and a plain-text respelling, for one book or every book; or, since 2.11.0, a
regular expression (below). There is no per-language scope, no phoneme field and no
acronym policy. Where word rules overlap, the longer wins, and of the same length a book's
own before every book's. Press and hold a
word, "Fix how it's said", type it as it sounds, hear it, save; a book being read starts
its sentence again, so the fix is heard at once. The page keeps the real spelling and the
highlight still follows the word. Lists are shared as a small JSON file (plain text, a word
and its respelling a line, is read too) and taken in on another phone, where its own rules
win (`pronunciation_list.dart`). All rules are listed in Settings → Reading rules, where
tapping one changes it in place and **New rule** adds one (2.11.0).

**Regular expressions** (2.11.0). The *Regular expression* switch makes a rule a pattern
(`SayRule.regex`, `"regex": true` in `rules.json`), used in any case and Unicode-aware; what
is said may put back what its groups caught (`$1` to `$99`, `${name}`, `$$` for a dollar
sign; `expandGroups`). Precedence where two rules would change the same words: what the
page and the presets leave out or say otherwise first; then the patterns, in list order, a
book's own before every book's; then the plain words, longest first. A stretch one rule
changed is not changed again. Patterns are tried a sentence at a time, and not at all on a
sentence over 3,000 characters. A pattern is refused when it is over 200 characters, not a
valid pattern, can match nothing at all, or could stall the voice (a repeat inside a
repeat such as `(a+)+`, a repeated choice such as `(a|b)+`, more than two unbounded repeats
of anything such as `.*`); one that takes over 250 ms on a sentence is used no more until
the app starts again. *Try it* shows what the voice will say for the held sentence or a
typed line before saving. Seven ready-made rules are offered: "Ch. 12" as "Chapter 12",
"Vol." and "Lv." the same, "5k" as "5 thousand", translators' notes in brackets left out,
tildes said as nothing, "Nooooo" shortened. A shared list carries patterns under
`patterns` in its JSON form.

**Match case and Whole words only** (Unreleased, from issue #102). Two switches in the rule's
dialog. *Match case* (`SayRule.matchCase`, `"case": true`) finds a word or a pattern only in
the capitals typed, so "US" can be "you ess" while "us" is left alone. *Whole words only*,
on unless turned off and offered for words alone (`SayRule.wholeWords`, `"inWords": true`
when off), lets a word be found inside longer ones: "colour" in "colourful". A pattern says
its own edges. Each setting makes a rule of its own (`SayRule.key`), a `rules.json` without
them reads as before, and a shared list carries them in its JSON form; its plain-text form
leaves out the words that have either, since a line of text cannot say so.

**Titles before a name** (2.9.2). For an English natural voice, "Mr. Bennet" is said as
"Mister Bennet", and so for Mrs., Ms., Dr., St. and ten more titles, because eSpeak-NG took
the title's full stop as a sentence's end and the name was lost
([04 §4.8](04-tts-engine-contract.md#48-phonemisation)). It is built in, not a rule: the
page still lights "Mr.", and the reader's own rules are applied first.

---

## 5.7 Skip rules — what gets read at all

Each row is an independent toggle, driven by `BlockRole` from the Document Model rather
than by pattern matching at speech time.

| Element | Default | Notes |
|---|---|---|
| Headings | read | with a distinct pause; optional pitch/rate offset |
| Page numbers | skip | PDF/EPUB `pagebreak` |
| Running headers & footers | skip | detected in PDF layout analysis |
| Footnotes & endnotes | skip | alternatives: read inline, or read at end of paragraph |
| Footnote reference markers | skip | the superscript numbers in the body text |
| Figure captions | read | |
| Image alt text | skip | |
| Tables | read | with optional cell coordinates |
| Code blocks | skip | |
| Math / MathML | skip | v1; spoken maths is a v2 project of its own |
| URLs | domain only | full / domain / skip |
| Citations `[12]`, `(Smith 2019)` | skip | |
| Front matter (copyright, ToC) | skip | |
| Bracketed content | read | |

Because these are role filters over the model, the reader can *visually* dim skipped
content while reading aloud, which makes the setting self-explanatory instead of
mysterious.

**As built (2.11.0).** Footnotes, page numbers, running heads, captions and pictures are
not read (`defaultSkippedRoles`); notes stay on the page in small type, their markers shown
and silent, and **Read notes aloud** reads footnotes and endnotes where they stand.
Bracketed citations are skipped. Tables are read a row at a time; front matter is passed
over. There are no separate toggles for page numbers, captions, alt text, code or
bracketed text.

**Skip presets** (`skip_presets.dart`, since 1.4.0), each switched on in Settings → Reading
rules for every book or for one book, in any book:

| Preset | What the voice passes over | Default |
|---|---|---|
| Authors' notes | an author's note, as web novels carry them ("A/N:", "Author's Note:" heading the paragraphs under it, "(A/N: …)" inside a sentence) | off |
| Translators' notes | the same for a translator ("TL note", "T/N", "Translator's note", "[TL: …]" inside a sentence) | off |
| Symbols and separators | rows of symbols between scenes ("* * *", "~ ~ ~", "o0o0o"), runs of them in a line, and marks at a word's edge that some voices read out by name (the stars of \*emphasis\*, the tilde of "Senpai~") | off |
| Chapter titles said twice | a line in a chapter's first paragraphs that repeats its title, or the part a fuller title repeats ("Chapter 12" then "Chapter 12: The Iron Keep") | off |
| Links said as their site | a web address said as its site, not letter by letter | **on** |

A preset never takes anything off the page, only out of what is said, as a footnote's
marker is: the page, the highlight and every saved place stay as they were. A line left
with nothing to say ("* * *", "।।।") is passed over by every voice.

**Lines the reader chose** ("Don't read lines like this", `SkipRule`). In web novels, for
one site or every site, such lines are left out of the chapters. Since 2.11.0, in any book
(web novels too), for this book or every book (`book` or `books` on the rule): holding a
line offers it, and the voice passes over a sentence that contains the text, or every
sentence of a paragraph of up to 300 characters that does (`skippedLine`); the page still
shows it ([03 §3.7](03-document-pipeline.md#37-text-normalisation-for-speech)). Settings →
Reading rules lists every skipped line with where it applies.

---

## 5.8 Playback and navigation controls

| Control | Behaviour |
|---|---|
| Play / pause | Pause completes the current word, not the current sentence — abrupt mid-word cuts feel broken |
| Rewind on resume | 0 / 1 / 2 / 5 seconds, or "back one sentence". Default: 1 sentence. Essential after a pause, because listeners lose the thread |
| Previous / next sentence | |
| Previous / next paragraph | |
| Previous / next chapter | |
| Seek bar | Scoped to the chapter, showing estimated time from measured RTF and current speed |
| Repeat sentence | Single tap replays the last sentence without moving the cursor |
| A-B repeat | Loop a range — for language learners |
| Continuous / stop at chapter end | |
| Sleep timer | 5/10/15/30/45/60 min, "end of chapter", "end of current sentence"; 30-second fade-out |
| Shake to extend | Optional; extends the sleep timer by 5 minutes without unlocking |

**As built (1.4.0).** Play and pause; pause waits for the word being said to finish if it
ends within 600 ms; after a pause longer than 3 seconds, Play goes back to the start of the
sentence. Previous and next chapter on the player, with a scrubber through the chapter (its
time estimated at the book's speed); on headphones, the lock screen and the notification,
next and previous go by a sentence (the default), 30 seconds or a chapter (`SkipBy`). Read
from here: press and hold a line. The sleep timer offers 15, 30 or 60 minutes or the end of
the chapter, and fades out over the last 30 seconds; at the chapter's end it pauses only
when the voice gets there. Not built: paragraph skips, repeat sentence, A-B repeat, "stop
at chapter end", shake to extend.

Since then: a skip with nothing about the voice changed queues speech already made for
that sentence and those after it, so it is heard at once even with a natural voice
(2.6.0); Previous, Next or a tapped sentence while that sentence is still being made goes
back to its start and reads all of it (2.9.2). Since 1.5.0 a chapter, bookmark or passage
picked while a book is listened to is only looked at: the voice reads on (or stays paused)
at its place, and only **Read from here** moves it.

**Audiobooks the reader has** (since 2.12.0, `audiobook_screen.dart`) have a player of
their own, as no sentence or word exists in them: back 10 seconds and on 30, previous and
next chapter and a chapter list, a scrubber through the chapter with the time left at the
speed chosen, the reading's speed presets (Android's `MediaPlayer`, pitch kept), and the
same sleep timer choices. None of this section's text controls (pauses, word gap,
pronunciation, skips) apply to them ([04 §4.1](04-tts-engine-contract.md#41-the-interface)).

---

## 5.9 Highlighting

| Setting | Options | Default |
|---|---|---|
| Granularity | word / sentence / paragraph / off | word where available, else sentence |
| Word style | background / underline / bold / colour | background |
| Sentence style | background tint / none | tint |
| Auto-scroll | keep the spoken line centred / near the bottom / off | centred |
| Timing offset | −500 to +500 ms | 0 |

The **timing offset** exists because different engines have different latency between
"the buffer says word N starts here" and "the user hears it", and headphone latency —
especially Bluetooth, where 150–250 ms is normal — adds to it. Users notice drift long
before they can articulate its cause, so a single calibration slider with a live
preview sentence is worth far more than any amount of internal correction.

Granularity degrades automatically: if `WordTimingSource` is `estimated`, word-level
highlighting is disabled in favour of sentence-level, with a note explaining that
precise highlighting needs a different voice. Better an honest coarse highlight than a
confident wrong one.

**As built (2.11.0).** One style: the sentence washed in the book's colour and the word
under the voice lit. The word is lit wherever its timing is the engine's or anchored to a
pause ([04 §4.7](04-tts-engine-contract.md#47-deriving-word-timings-for-neural-engines));
in a stretch where it is only `estimated`, the sentence alone is marked. A stretch is
trusted up to 6 seconds without a pause (3.5 seconds before 1.5.0). A cloud voice's words
are lit from the service's own times (ElevenLabs, Google's marks); for the rest (OpenAI,
Azure, Google's Chirp and Studio voices) the guessed times are marked estimated (2.11.0)
and worked out from the pauses as a natural voice's are, so a long stretch with no pause
lights the sentence ([04
§4.11](04-tts-engine-contract.md#411-voices-on-the-readers-own-key)). The page follows the
voice, with "Back to reading" after the reader scrolls away, and on pages the page turns
when the voice reads onto the next one. **Highlight timing**, −200 to +400 ms, is kept for
each route (Bluetooth, and the speaker and wired headphones). There are no choices of
granularity or style.

---

## 5.10 Multi-voice and language

| Setting | Purpose |
|---|---|
| Voice per language | Auto-select the right voice when a book switches language |
| Auto language switching | on/off; requires agreement across consecutive blocks before switching |
| Heading voice | Optionally read headings with a pitch/rate offset, or a different voice |
| Quote voice | Optionally read quoted dialogue with a pitch offset — a light "narrated" feel |
| Fallback voice | Used when no voice matches the detected language |

Per-character voices for dialogue are explicitly a v2 idea; doing it well needs speaker
attribution, which is a research problem, not a settings toggle.

**As built (1.4.0): voice per language and a dialogue voice.** Each language keeps the
voice last chosen for it, and a book can have its own voice
([04 §4.9](04-tts-engine-contract.md#49-engine-selection-and-fallback)). A **dialogue
voice**, chosen per book, reads the words inside quotation marks (“ ”, " ", « », 「 」, „ “),
the narrator the rest; a sentence is made in pieces, one per voice, and its word timings
shifted per piece (`dialogue.dart`). Since 1.5.0 each side's own silence is trimmed where
a quote meets its narration and the two are joined a tenth of a second apart
(`joinGapMs`): no half-second gaps, no words run together. There is no automatic switching by
language within a book, and no heading voice or pitch offset.

**As built (2026-10-31): a voice per character, experimental** (`speakers.dart`, `cast.dart`).
Who says each quotation is found from English speech tags on either side of it ("…," said
Elizabeth; Elizabeth said, "…"), "he" and "she" for the last named speaker of that sex where
nobody else of it has been named since, a character's own beat beside the words, "his
wife"/"her husband" through a Mr. and Mrs. of one name in the scene, and the turns of a
two-person exchange (stopped by a third person, a line spoken to the one it would be given
to, a thought, or a long stretch of narration). A line it cannot place stays in the dialogue
voice. A book's characters are listed on its page, most lines first; each can be given the
dialogue voice, the narrator's, or a voice of the book's language, kept per book with its
other voices (`ListeningPrefs.castByBook`, so backups carry it; sync carries no per-book
voices). At most four voices for the characters, and a natural one only while the phone keeps
its model loaded with the narrator's and the dialogue voice's: reading never holds more models
than the phone does, nor reloads one between two characters' lines. Measured on Pride and
Prejudice against 512 paragraphs labelled by hand (`app/test/speakers_pp.tsv`): about half are
given a speaker, and all but one of those rightly; on chapters labelled after the rules were
settled, a quarter to a third were given one, every one right but one.

---

## 5.11 Presets

Presets set many controls at once and are the primary way most users will ever touch
this surface. The full control panel exists for the people who want it; nobody should
have to use it.

| Preset | Speed | Pitch | Word gap | Sentence pause | Other |
|---|---|---|---|---|---|
| **Natural** | 1.0x | 0 | 0 ms | 350 ms | default |
| **Audiobook** | 1.0x | 0 | 0 ms | 500 ms | paragraph 900 ms, light compression |
| **Study** | 0.9x | 0 | 60 ms | 600 ms | footnotes read at end of paragraph |
| **Skim** | 2.0x | 0 | 0 ms | 200 ms | skip captions and tables |
| **Dyslexia-friendly** | 0.85x | 0 | 150 ms | 700 ms | word highlighting on, auto-scroll centred |
| **Language learning** | 0.7x | 0 | 250 ms | 900 ms | A-B repeat available, per-word synthesis for maximum clarity |
| **Night** | 0.95x | 0 | 0 ms | 400 ms | strong compression, −6 dB, sleep timer 30 min |

Presets are editable and users can save their own.

**As built (1.4.0, unchanged in 2.11.0).** Seven style presets (`SpeechPreset.all`), named
Natural, Audiobook, Study, Skim, Dyslexia, Learning and Night, with the speed, word gap
and pauses above; Audiobook adds paragraph 900 ms and light compression, Night strong
compression and −6 dB. A preset sets only the voice's sound: none of the "Other" column
beyond loudness was built (footnotes, skipped captions, A-B repeat, per-word synthesis, a
sleep timer). Changing any value in Fine-tune makes the style custom; presets cannot be
saved under a name of one's own.

---

## 5.12 Settings persistence and scope

| Scope | What lives here |
|---|---|
| Global | default voice per language, presets, pronunciation dictionary (global), highlight style, timing offset |
| Per book | speed, voice, skip rules, per-book pronunciation entries, reading position, sleep-timer preference |
| Per device | audio output preferences, downloaded voices, memory tier |

Per-book overrides are the important nuance: a user who reads novels at 1.0x and papers
at 2.0x should never have to change the setting twice, and per-device scoping means a
phone and a PC can have different downloaded voices without fighting each other during
sync.

**As built (2.11.0).** The listening settings live in `prefs.json`
([11](11-data-model-and-storage.md)): globally the style and its values ("Shorter pauses
when faster" among them), the voice for each language, each phone voice's pitch, the
highlight timing per route and what the skip buttons do; per book its voice, dialogue
voice, character voices and (if given) its own speed; the place in the book's own
`cursor.json`. Pronunciation and regular-expression rules, skipped lines (for sites and
for books) and the skip presets chosen, for every book and per book, are in `rules.json`
at the library's root. All of these go in
backups. Downloaded voices are the phone's own and never backed up. Keys for voices on the
reader's own key, Azure's region and OpenAI's model and narration style are in `Secrets`
in the app's own storage, never in a backup; so are the sentences those services made,
kept for hearing again, and the voice log. Opt-in sync carries places, quotes, bookmarks
and listening time, not voices.

## 5.13 Since 2.15.0

- **Hyphenation has no switch of its own.** It follows Justify text and the book's
  language ([03 §3.13](03-document-pipeline.md#313-hyphenation-where-text-is-laid-out-only-2150)).
- **The opening words made ahead** (`PlaybackScheduler.makeAhead` / `dropAhead`). With a
  natural voice, once it is loaded and the book's page has settled, the first clause at
  the place (or a short sentence whole) is made at low priority. Play uses it only if it
  matches exactly (sentence, cut, speed, voice, pause, no levelling), and it is dropped
  when the page closes. The voice itself starts loading at the tap that opens the book
  (`warmVoiceFor`). No setting.
