# 04 — TTS Engine Contract

Every voice, from the phone's own to Kokoro running on ONNX Runtime to a cloud voice on
the reader's own key, enters the app the same way: PCM plus word timings
([Contract B](02-architecture.md#25-contract-b--the-synthesis-result)).
This document says what each voice gives, what TomeVoice has to add, and what was
measured on a real phone. State as of 2.12.0 (3 December 2026; what it added is marked *2.12.0*), Android only.

## 4.1 The interface

The first design drew an abstract `TtsEngine` class with one adapter per engine. As
built there are four paths, each ending in the same `SynthesisResult`:

| Voice | Made by | Returns |
|---|---|---|
| **The phone's voices** (Google's, Samsung's, any installed TTS engine) | `SpeechService.synthesise` (Dart) -> `ReadingCore.kt`: one warm `TextToSpeech`, `synthesizeToFile` into the cache | A 16-bit WAV and every `onRangeStart` event, verbatim |
| **Natural voices** (Piper, Kokoro, Kitten) | `NeuralEngine` (`neural_voices.dart`) on a worker isolate: sherpa-onnx `generateWithConfig` | Float samples; no word timings |
| **Voices on the reader's own key** (ElevenLabs, OpenAI, Google Cloud, Microsoft Azure; both builds) | `ElevenLabs.synthesise` (`eleven_labs.dart`) and `CloudVoices.synthesise` (`cloud_voices.dart`): one HTTPS request a sentence, straight from the phone to the service | A 16-bit WAV at 24 kHz and range events laid out as Android's are (§4.11) |
| **A book's own narration** (EPUB 3 media overlays) | `narration.dart` with `NarrationAudio.kt`: clips decoded from the EPUB by `MediaCodec` | 16-bit samples at the file's rate; the clips' place in the text |

`SpeechService.synthesise` picks the path by the voice's name (`elevenlabs:`, `cloud:`,
`neural:`, or a phone voice). `SpeechService.wordTimingsFor` then gives every result its
word timings: the engine's own where it reported them, otherwise worked out from the
pauses in the audio (§4.7). The pipeline ([02 §2.6](02-architecture.md#26-the-audio-pipeline))
runs on a background isolate and the PCM goes to the one streaming player. Saving a book
as audio makes every sentence the same way and hands it to an encoder instead (§4.12).

Three rules no path may break:

1. **Return PCM, never play audio.** A path that plays sound has taken control away from
   the pipeline and every downstream feature breaks. Nothing calls `speak()`.
2. **Always return word timings.** If the voice does not give them, derive them, and
   mark the source honestly.
3. **Be cancellable.** A jump calls `cancelSynthesis`: the phone's engine stops at once,
   a natural voice stops at the next piece of its sentence (§4.5), and a sentence still
   waiting for its turn is dropped before it is made. A cloud request already sent is
   let finish, and its answer thrown away if it was overtaken.

**What is not a voice (2.12.0).** A comic's words come from OCR, a page as it is
listened to, and are spoken by the book's voice down these same paths
([03 §3.11](03-document-pipeline.md#311-comics-after-2112)). An audiobook the reader has
is not synthesised at all: it is played by Android's `MediaPlayer` (`AudiobookPlayer.kt`),
outside Contract B, with no word timings and none of the pipeline's stages; its speed is
`MediaPlayer`'s own, pitch kept ([03 §3.12](03-document-pipeline.md#312-audiobooks-the-reader-has-after-2112)).

## 4.2 Capability matrix

What each voice gives, and what TomeVoice therefore does itself.

| Capability | The phone's voices | Piper | Kokoro, Kitten | Own-key voices | A book's narration | Windows WinRT (not built) |
|---|---|---|---|---|---|---|
| PCM | `synthesizeToFile` -> WAV | `generateWithConfig` | `generateWithConfig` | 16-bit PCM at 24 kHz over HTTPS | decoded from the EPUB | `SynthesizeTextToStreamAsync` |
| Word timings | **yes** on Google's TTS: `onRangeStart`, a word at a time, with its frame (§4.3) | none: from pauses | none: from pauses | ElevenLabs: each letter's time; Google: SSML marks; the rest guessed, then put right from pauses (§4.11) | each clip's stretch of text, from the SMIL | stream markers |
| Rate | `setSpeechRate` | the model's `speed` (a real duration change) | the model's `speed`, at most 1.5×; faster is stretched from that (WSOLA, pitch kept) | made at 1×, stretched here (WSOLA, pitch kept) | WSOLA in Dart, pitch kept | `Options.SpeakingRate` |
| Pitch | `setPitch`, per voice | none | none | none | none | `Options.AudioPitch` |
| Volume, loudness | the pipeline's gain | the pipeline's gain | the pipeline's gain | the pipeline's gain | the pipeline's gain | `Options.AudioVolume` |
| Word gap | **none** | **none** | **none** | **none** | not applied | **none** |
| Voices | whatever the phone has installed | one model per voice | 29 speakers in one Kokoro model, 8 in Kitten's | the account's (ElevenLabs), OpenAI's 13, or the list Google and Azure send | the recording | installed Windows voices |
| Offline | usually; some voices need the network | yes, once downloaded | yes, once downloaded | no; a sentence heard before is kept on the phone | yes | yes |

**No voice offers word-gap control, and no natural or cloud voice offers pitch.** Word
gaps are TomeVoice's own on every voice. Pitch on natural voices would need a
formant-preserving shifter in DSP; none was built, so only the phone's own voices take a
pitch (`takesPitch`): for a natural, ElevenLabs or cloud voice, Fine-tune has no pitch
slider and its pitch row says the voice speaks at its own pitch (for ElevenLabs and cloud
voices since 2.11.0; before, a slider was shown that did nothing)
([C-14](09-challenges-and-solutions.md#c-14)).

A natural voice's rate is its own, with one exception: when the reader changes the speed
while it reads, what it has already made is played at the new speed by WSOLA first, so the
change is heard at once (§4.10).

## 4.3 Adapter: Android system TTS

The workhorse. Zero download, low memory, and the only free voice that hands over word
timings.

**Synthesis.** `TextToSpeech.synthesizeToFile()` with a per-utterance id, writing a WAV
into the cache, read and deleted. Two things learned on the phone shape it:

- **One warm engine.** Creating a `TextToSpeech` per sentence (a service bind and a
  model load each time) was unusable. `ReadingCore.kt` keeps one, made with the Flutter
  engine, for listing engines and voices and for synthesis. Do not put a
  `shutdown()` back at the start of a sentence.
- **One sentence at a time.** Android keeps a single `UtteranceProgressListener`; two
  overlapping `synthesizeToFile` calls steal it and playback dies after one sentence.
  `SpeechService.synthesise` is strictly one at a time, for every voice, and the next
  sentence is not asked for until the last has returned its PCM.

**Word timings, and the parameter order.**
`UtteranceProgressListener.onRangeStart(utteranceId, start, end, frame)` has existed since
API 26, TomeVoice's `minSdk`. The platform documents its fourth parameter as "the position
in frames in the audio of the request where this range is spoken", and warns that it is
"only called if the engine supplies timing information". Both were checked on the
developer's phone (Nothing A059, Android 16, Google's TTS) on 2026-09-02:

- **It fires a word at a time:** 17 events for a 17-word test sentence, with frame
  positions inside the 129,621-frame buffer at 24 kHz.
- **The parameters do not arrive in the documented order.** Google's TTS delivers
  `(frame, charStart, charEnd)`, the order of the engine-side
  `SynthesisCallback#rangeStart(markerInFrames, start, end)` it forwards. Read as
  documented, every word sat at frame 3, 9, 15…, all the injected silence went to the
  front of the buffer, and edge trimming removed it: the word-gap setting seemed to do
  nothing. The layout is therefore **detected, not assumed**
  (`SpeechService.decodeTimings`): character offsets are bounded by the text's length and
  frame positions are not, so whichever column runs past the text length is the frame.
  Each run records which layout it saw (`frameFirst`, `documented`, `ambiguous`). Since
  1.5.0 an `ambiguous` run (a short sentence whose numbers are all small) is not kept as
  a guess: its timings are worked out from the audio, as for a voice that reports none
  (§4.7). Do not "simplify" this away.
- **Google's TTS hides its sentence pause inside a word.** It leaves about 360 ms after a
  sentence's full stop and reports the next range only when the pause is over, so the
  pause falls inside the last word's span. Do not assume every silence in the audio is
  one TomeVoice made.

A voice that reports no ranges at all gets its timings from the pauses in its audio,
as a natural voice does (§4.7). The phone had one TTS engine, so how other engines
report is still unmeasured (a Qualcomm speech package was installed but does not register
as a TTS engine).

**Avoid SSML.** With SSML, `start`/`end` index the SSML string, not the plain text.
TomeVoice sends plain text and does pauses itself.

**Choosing a voice.** Never force a locale: `engine.language = Locale.US` on a phone
without US English data selected a small embedded fallback voice, which is what made the
first spike sound poor. Voices are listed as the engine has them, and the language comes
first when picking one: the first fix sorted by quality and name only and chose an Arabic
voice for English text. As built: installed, then offline, then the phone's own region,
then the engine's quality (`SpeechService.pickVoice`). Google's `xx-YY-language` alias,
the same speaker as another voice, is hidden where the region lists its speakers.

**A language with letters of its own** (Bengali, Hindi, Arabic and others) is never
handed to a voice that cannot read them (2.4.0, `VoiceCatalog` in `voices.dart`). With no
such voice on the phone, the book says so ("No Bengali voice in this speech engine")
before reading starts. On some phones an English voice handed Bengali crashed its engine
on every sentence ("Synthesis failed (code -4)") and the phone slowed right down. When
another installed engine has the language (Google's beside Samsung's), the voice list
offers it in one tap.

**Rate and pitch.** `setSpeechRate` carries the reader's speed (0.5× to 3×). Pitch is
each voice's own (`ListeningPrefs.pitchByVoice`), because any `setPitch` other than 1.0
makes Google's TTS switch the voice to an older, rougher model (`lstm-embedded` instead of
`seanet-embedded`, seen in logcat); speech rate does not
([05 §5.2](05-tts-controls-spec.md#52-pitch)).

**When the engine fails.** A line with no letter or digit in any script is not sent (a
Bengali book's "।।।" dividers timed out on Google's online voice). A network failure is
tried twice more, after 0.7 and 1.4 seconds, before reading stops with a message saying
the voice needs the internet. Since 2.4.0 a failure that every sentence would repeat stops
reading at once with a line saying why, instead of retrying for minutes
(`PlaybackScheduler.engineHint`): no answer from the engine in 30 seconds
(`TTS_TIMEOUT`, often a voice listed but never downloaded), the engine's service crashing
(Android's error -4), or a voice not downloaded (-9).

## 4.4 Adapter: Windows WinRT

**Not built: Windows is not started** ([08](08-platform-windows.md)). The plan, kept for
if it is: `Windows.Media.SpeechSynthesis.SpeechSynthesizer` through a small C++/WinRT
plugin of TomeVoice's own, because `flutter_tts` is a play-the-text API where Contract B
needs bytes and markers ([ADR-013](10-decisions-adr.md#adr-013)).
`SynthesizeTextToStreamAsync` returns a WAV stream; with
`Options.IncludeWordBoundaryMetadata = true` its markers carry text and time offsets; rate,
pitch and volume are in `SpeechSynthesizer.Options` (since Windows 1709), and
`AppendedSilence` and `PunctuationSilence` (since 1803) could do part of the pause
shaping natively. The "natural" voices installed through Windows Settings are not always
reachable through this API; probe and report rather than promise them.

## 4.5 Adapter: Piper via sherpa-onnx

The default natural tier: one model per voice, fast enough for most phones.

**What ships.** Nothing in the APK. `tools/voice_catalog.py` builds
`app/assets/voices/catalog.json` from every Piper voice in sherpa-onnx's `tts-models`
release that comes in full precision: **180 voices in 42 languages** (unchanged since
1.4.0), each with its language, quality, download size (25 to 125 MB), a sample to hear
and the licence of the recordings it learned from ([06](06-voice-catalog-and-licensing.md)).
A voice is downloaded only when the reader picks it, from
`github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-<id>.tar.bz2`,
resumably, and unpacked file by file on another isolate into `voices/piper-<id>`. Since
2.3.0 a download keeps going with the app behind others or the screen off, under one
quiet notification ([07](07-platform-android.md)).

**Full precision only.** The half-size (fp16) models abort ONNX Runtime on the phone
("Failed to find kernel for com.microsoft.Gelu … float16"): it has no fp16 kernel for one
of their layers on CPU.

**Synthesis.** `NeuralEngine` runs sherpa-onnx on a worker isolate that keeps the model
loaded (loading takes a second or two). It holds one model, or two on a phone with at
least 5,200 MB of memory as Linux counts it (`NeuralEngine.slotsFor`), and lets them go
after 3 minutes unused. A sentence over 200 characters is made in pieces cut where it
pauses anyway (`clausePieces`, at least 70 characters each), so a jump stops at the next
piece instead of waiting for the whole sentence; the pieces are joined with a natural
pause and their joins become known points for the timings. (Before 1.5.0 the cut came
sooner, and left many short silences mid-sentence.) A worker that dies or stops answering
fails its sentence, and reading goes on in the phone's voice (§4.9).

**Priority.** The worker sets its own threads and ONNX Runtime's to a lower priority
(Linux nice 10) when well ahead, so scrolling and animation keep moving while a voice
reads, and back to the screen's priority when little is queued or a sentence is called
off. A book's voice warmed up as the book opens loads at the lower priority (2.6.5), not
over the page being drawn. How the scheduler keeps a natural voice ahead of the listener
is in §4.10.

**Rate.** The model's `speed`: a real duration change, not resampling.

**Pitch.** Not available, and no DSP shift is built.

**Measured on the developer's phone** (Nothing A059, *Alice* at 2×, 60 s each):

| | CPU | Memory | Speed |
|---|---|---|---|
| Idle | 0.3% | 213 MB | |
| Google's voice | about 20% of a core (the app plus Google's TTS process) | about 404 MB (the app plus Google's TTS process) | |
| Kristin (Piper, medium) | 70% average, bursts to 158% | 537 MB | 10.9× real time |

Battery over a long session is not measured. After a download TomeVoice runs its own
speed test on the phone (one long English sentence, a Chinese one for a Chinese voice,
timed after a first call has loaded the model) and keeps the result with the voice (`speed-test.txt`): seconds of
speech made per second of work. The voice log notes each voice's result (§4.13). On a slow
phone the app's advice is a **Low** voice or the phone's own: they ask far less of it (34
voices in the catalogue are low or x_low quality).

**Licensing.** Piper's engine moved from MIT (`rhasspy/piper`, archived) to GPL-3.0
(`OHF-Voice/piper1-gpl`); TomeVoice uses Piper's *models* through sherpa-onnx
(Apache-2.0) either way. The voices themselves carry mixed licences
([06 §6.4](06-voice-catalog-and-licensing.md#64-the-per-voice-trap)).

## 4.6 Adapter: Kokoro via sherpa-onnx

The premium tier. Kokoro-82M is a StyleTTS2-family model, Apache-2.0, with many speakers
in one model and quality close to paid commercial voices. Kitten (KittenML's nano 0.8,
Apache-2.0) is the small one: eight American English speakers in one 61 MB download.

**Why it is not the default.** Memory. Measured on an iPhone 15
([sherpa-onnx issue #2374](https://github.com/k2-fsa/sherpa-onnx/issues/2374)):

| | Package | Runtime footprint | Synthesis time |
|---|---|---|---|
| fp32 | 319 MB | 837 MB | 19.41 s |
| int8 | 103 MB | 786 MB | 39.13 s |

int8 saves download but barely any runtime memory, and doubles synthesis time
([ADR-007](10-decisions-adr.md#adr-007)).

**As built (1.4.0, unchanged in 2.11.0):** `kokoro-multi-lang-v1_0`, full precision, a
334 MB download with 29 speakers (Hindi among its languages). It holds about 850 MB while
it reads, so:

- it is **offered only on a phone with at least 5,200 MB of memory** as Linux counts it
  (a 6 GB phone), `minMemoryMb` in the catalogue; a smaller phone sees what it needs
  instead of a download button;
- it is **read with only once the phone's own speed test shows it keeps up**
  (at least 1.05 seconds of speech per second of work, `NeuralVoices.keepsUp`;
  `mustKeepUp` in the catalogue); on many phones it cannot, and it would leave pauses
  between sentences;
- it is never pre-selected, and is unloaded with the others after 3 minutes unused.

Kitten has neither gate (`minMemoryMb` 0, `mustKeepUp` false).

**Rate.** Native `speed`. **Pitch.** None.

**Voices.** One model, many speaker embeddings, so switching speaker is free once
loaded; the pack is downloaded, tested and removed as one. The speed test of a shared
model is run in one of its English speakers, as the test sentence is English.

**A known fault, and its fix.** At 2× and faster Kokoro swallowed a short name after a
title ("Mr. Bennet") even with the title said in full (§4.8): the model divides each
sound's length by the speed and rounds it to whole frames of about 25 ms, so a short, weak
sound came out a frame long. Since the change after 2.13.0, the worker asks Kokoro's and
Kitten's models for at most `fastestModelSpeed` (1.5) (`modelSpeedFor`,
`neural_voices.dart`) and stretches the joined sentence to the speed asked with WSOLA
(`atAskedSpeed`, `TimeStretchStage.stretch`), moving the frames its pieces were joined at
(the word timings' anchors, §4.7) with it. The WAV it gives back is at the speed asked, so
the scheduler's restretch and the word timings found in it are as before. The cost: above
1.5× the model makes up to a third more sound for each sentence (at 2×), and the stretch
is added. Piper is asked for any speed, as before.

## 4.7 Deriving word timings for neural engines

Both word highlighting and word-gap injection depend on word timings, and natural voices
give none. The first design ranked four strategies: (1) read the model's own durations,
(2) synthesise word by word, (3) forced alignment with a second model, (4) share the
sentence's length out over its words by character count, with the UI dropping to
sentence highlighting for (4).

**As built: pauses as anchors** (`PauseAligner`, `packages/tomevoice_audio/lib/src/align.dart`).

Sharing a sentence out by character count drifts: against an engine's own timings it was
271 ms out on average and 610 ms at worst, and the highlight, the word gap and the page
turns all followed it. Part of that was the engine's own silence before and after the
speech, shared out as if it were words; the rest built up word by word.

But the audio says one thing for certain: where the voice pauses. The text says where it
ought to (commas, full stops, dashes). The aligner matches the two in order, then shares
out each stretch between two pauses over its own words, so a guess that runs fast or slow
is put right at the next pause instead of carrying on to the end of the sentence. Pauses
shorter than 70 ms are not looked for (a stop consonant can be silent that long), and
quieter than −40 dB relative to the loudest moment is not voice. Where a sentence was
made in pieces (a long sentence, a first clause made alone, the narrator's and the
dialogue voice's parts), the joins are known points too.

The words of a stretch shorter than 6 seconds (`trustedSpanMs`) are `anchored`, and
highlighted word by word. A longer stretch with no pause found keeps its words
`estimated`, and the reader highlights the sentence there rather than a confidently wrong
word. The limit was 3.5 seconds until 1.5.0: a natural voice's long clauses, with no pause
deep enough to find, lost their word highlight now and then in every chapter. The
document's own word units are used, so Chinese and Japanese, which have no spaces, align
a character at a time. The same aligner serves a phone voice whose range events cannot be
read for sure (§4.3).

Cloud voices without timings of their own have their words first shared out over the
speech by `CloudVoices.estimateWords` (§4.11); since 2.11.0 those guesses are marked
estimated and go through this same aligner, as a natural voice's would.

Not built: (1) needs sherpa-onnx to expose the duration predictor, which it does not;
(2) would flatten prosody; (3) would mean a second model and a second inference per
sentence.

## 4.8 Phonemisation

Neural TTS models do not consume letters; they consume phonemes. The grapheme-to-phoneme
front end Piper (and Kokoro) were trained against is **eSpeak-NG**, which is **GPL-3.0**.

An early version of this section said sherpa-onnx had "removed the eSpeak-NG and
`piper-phonemize` dependencies to stay cleanly Apache-2.0". **That was false**
(checked 2026-09-01): the removal is a proposal for a future 2.0.0
([issue #3731](https://github.com/k2-fsa/sherpa-onnx/issues/3731), opened 2026-07-08),
and the 1.13.x line still bundles eSpeak-NG ("Fix installing espeak-ng-data directory",
v1.13.5's release notes). Under TomeVoice's own GPL-3.0
([ADR-014](10-decisions-adr.md#adr-014)) that is harmless.

**Our position:**

- **Use eSpeak-NG**, as shipped inside sherpa-onnx: it produces the phoneme distribution
  the models expect.
- **Pin the version.** `sherpa_onnx: 1.13.8` in `app/pubspec.yaml` (still so in 2.11.0).
  If 2.0.0 drops eSpeak-NG, the escape hatches are a supplied `lexicon.txt` or
  pre-tokenised phoneme strings; review deliberately before crossing that boundary
  ([recheck triggers](10-decisions-adr.md#recheck-triggers)).
- **Per-voice licences are a separate question** from the engine's, and GPL-3.0 does not
  settle them ([06](06-voice-catalog-and-licensing.md)).

Two Chinese Piper voices (`zh_CN-chaowen-medium`, `zh_CN-xiao_ya-medium`) come with a
`lexicon.txt` and rules for numbers and dates instead of eSpeak data, and are read
through those (`frontend: lexicon` in the catalogue).

**Titles before a name.** eSpeak-NG takes the full stop of "Mr." before a capital letter
as the end of a sentence, and the voice said "Mister." and "Bennet" as two sentences: the
name came out garbled or not at all. Since 2.9.2 an English natural voice is given the
title in full (`sayTitles` in `reading_rules.dart`, called by `spokenBy`): Mr., Mrs., Ms.,
Dr., St., Prof., Capt., Col., Gen., Lt., Sgt., Rev., Mme., Mlle. and Messrs., each only
before a capitalised word and only as written ("MR." is left). "St." is "Saint" only when
the word before it is not capitalised ("St. John", not "Main St. Then"). The page still
lights "Mr.", and the reader's own pronunciation rules are applied first. Other languages
and the phone's voices are left as written.

There is no Piper voice for Bengali in sherpa-onnx's release, so a Bengali book uses the
phone's voice ([12](12-roadmap-and-milestones.md)).

## 4.9 Engine selection and fallback

Which voice reads a book, as built:

1. The voice the reader chose for this book on its page.
2. Else the voice they use for the book's language (a language's usual voice must speak
   that language).
3. Else the phone's best voice for the language (§4.3), or a related language's where the
   phone has none: Ukrainian, Belarusian, Bulgarian, Serbian and Macedonian in a Russian
   voice, Urdu in a Hindi one, Persian in an Arabic one.

A natural voice is used only once the reader has chosen one; nothing downloads by
itself. A voice on the reader's own key is used only once they have added a key and
picked one of its voices (§4.11). On top of the narrator's voice, a book can have a
dialogue voice and, in English books, a voice per character
([05 §5.10](05-tts-controls-spec.md#510-multi-voice-and-language)).

**Failure.** A natural voice that fails (a model that will not load, a worker that dies)
does not stop the book or skip sentences: the phone's voice for the book's language reads
on in its place (`fallbackVoiceOf` and `_fallBack` in `scheduler.dart`), from the piece
where it failed, saying none of it twice. A failed natural voice is not asked again in
that reading. A natural dialogue voice gives way to the narrator's, and a character's
voice to the dialogue voice. A line on screen says what happened. A voice that fails and
cannot be replaced says so instead of going quiet.

A paid voice (ElevenLabs or a cloud voice) fails with a `PaidVoiceError` that says why
and whether it will likely pass. One that will pass (no network, the service busy or in
trouble: 429 or 5xx) is asked for the same sentence again twice, after 0.9 and 1.8
seconds; then the phone's voice reads on "for now", and the paid voice is tried again
after two minutes, so a tunnel does not lose it for the rest of the book. One that will
not pass (the key refused, no credit or billing, a voice the service does not have) gives
way to the phone's voice for that reading, and the line on screen gives the service's
reason.

**A voice that cannot keep up** is not a failure, and is not replaced. Since 2.8.0, when a
natural voice runs dry twice at one speed because it makes speech slower than it is said,
the reader is told once, for that speed: "… can't keep up at 2× on this phone, so there
are gaps. A slower speed, or the phone's own voice, reads without them"
(`_fellBehind`).

## 4.10 Keeping a natural voice ahead

The player streams: sentence n+1 is queued behind n before n ends, so a voice that makes
speech faster than it is said is never heard to stop. A natural voice on a slow phone can
be only a little faster than speech, or slower, and nothing of a sentence is heard until
it is all made. Several changes since 1.4.0 keep it ahead. All are in
`PlaybackScheduler._fill` and `_restretch` (`scheduler.dart`).

**The first sentence in pieces.** Since 2.6.0, for every voice, the first sentence after
Play, a skip or a change has its first clause made and queued alone, then the rest
(`firstClauseEnd`: a sentence of 70 characters or more, cut after a comma, semicolon,
colon or dash with at least 30 characters before it and 25 after, never inside a number
such as "1,000"; not in a sentence whose quotation goes to a dialogue voice). With the
phone's voice that saved most of a second on every start. Since 2.8.0, with a natural
voice, the rest of that sentence is queued a piece at a time too (over 80 characters,
pieces of at least 40), so the first is heard while the next are made. Made whole, the
rest of a long one came seconds after its first clause.

**Clause pieces while little is queued.** Since 2.9.2, with a natural voice, any sentence
is made a clause at a time while less is queued ahead than making it whole should take,
with 1.5 seconds to spare, or less than 3 seconds in all (`makeInPieces`, `piecesBelowMs`,
`piecesMarginMs`). How long a character takes is learnt from the sentences made so far:
the slower of what was learnt and the newest sentence leads, so a slow stretch is answered
at once and forgotten gradually. Comfortably ahead, sentences are made whole again, which
sounds better. The trigger was the owner's phone, where Kokoro made a sentence in 83 to 86%
of the time it takes to say, so nothing built up ahead and the voice ran dry three times,
for 1.2 to 1.7 s each.

**A change of speed heard at once.** Before 2.8.0 a natural voice went silent for seconds
after each change of speed (6.2 s on one phone) while what it had made was thrown away.
Now a change of speed alone, while a natural voice reads, plays what is already made at the
new speed with its pitch kept (WSOLA, `restretchAll` on another isolate), from the start
of the sentence being heard; the voice makes what follows at the new speed itself. Each
made sentence keeps what the voice made, so it is always stretched from that, never
stretched twice. A ratio outside 0.6 to 1.7 (`restretchRange`, such as 3× to 1×) smears,
and is made again as before. A change of anything else (voice, pitch, pauses, a
pronunciation) is made again too. Changes are gathered for 300 ms after the last tap
(`remakeAfter`), so several taps restart the voice once, and the old speech plays on until
the new is ready.

**The sentence being made is kept.** Since 2.9.2 the sentence the voice is making when the
speed changes is not called off: it goes on, and is stretched to the speed of the moment as
it is queued (`_queue`). Called off, it was made again from nothing: on the owner's phone
a sentence took 4.3 s to make after two changes of speed, and the voice ran dry for 1.2 s.
Two quick changes in a row both count (`_changes`): before, the second was dropped and the
voice went on at one speed while what came after was made at another.

**Skips reuse what was made.** Next, Previous or a tapped sentence, with nothing about the
voice changed, queues speech already made for that sentence and those after it rather than
making it again (`play(reuse: true)`, 2.6.0). A move made while a sentence was still being
made goes back to its start and reads all of it (2.9.2).

**Loaded before it is needed.** A natural voice let go after three minutes paused is
loaded again the moment Play is pressed, while what was made before the pause plays
(`_warmNatural`, 2.6.2). Left to the next sentence, the load came on top of making it: on a
slow 32-bit phone that left ten seconds of silence.

## 4.11 Voices on the reader's own key

Tier 3 of the first design ([06 §6.2](06-voice-catalog-and-licensing.md#62-the-tier-model)),
built in 2.9.0 and gathered on one screen in 2.9.1 (Settings → Listening → **Voices on
your own key**, `voice_keys_screen.dart`). ElevenLabs, OpenAI, Google Cloud and Microsoft
Azure, each on a key from the reader's own account, paid by that account. There is no
TomeVoice account or server: the phone talks to the service and nothing else sees the
text. The Google Play build left all of this out through 2.12.0; after it, both builds have
it alike (the Play Console's Data safety form says the book's text is shared with the
service the reader picks).

A key is kept only once the service has answered to it (its voice list, or for OpenAI its
models), in `Secrets` in the app's own storage, never in a backup, and shown only as its
last four characters. Once added, the voices that speak the book's language show in every
book's voice list under *On your own key*, a few per service with *All … voices* for the
rest; a book in a language the phone has no voice for gets them too.

**Each sentence is asked for once, at normal speed, and kept.** The request is for 16-bit
PCM at 24 kHz. The sentence is kept on the phone under a hash of what makes the speech
(the voice, the model, for OpenAI the narration style, and the text), with its word times
beside it. Hearing it again, at any speed, costs nothing more: another speed is made on
the phone by WSOLA, pitch kept (`TimeStretchStage.stretch`, 0.5× to 3×), and the word
times are divided by the speed. ElevenLabs keeps up to 400 MB, the three cloud services
400 MB between them; the sentences least lately heard go first. The kept sentences are
counted on each service's screen and can be cleared there.

| Service | What is asked | Word times |
|---|---|---|
| **ElevenLabs** (`eleven_labs.dart`) | `/v1/text-to-speech/<voice>/with-timestamps`, the Flash (`eleven_flash_v2_5`, half the credits) or Multilingual (`eleven_multilingual_v2`) model, with up to 600 characters of the sentence before and after as `previous_text` and `next_text`, so the voice carries on in one tone instead of saying each sentence cold | exact: when each letter is said, from the answer's alignment |
| **OpenAI** (`cloud_voices.dart`) | `/v1/audio/speech`, `gpt-4o-mini-tts` (the default, told how to read: an audiobook narrator's style the reader can rewrite), `tts-1` or `tts-1-hd`; 13 voices, four of them only with the Mini model | guessed, then put right from pauses |
| **Google Cloud** | `v1beta1/text:synthesize`, `LINEAR16`. The text is sent as SSML with a `<mark>` before each word and `enableTimePointing: SSML_MARK` (charged for the words only). Chirp, Studio and Journey voices take no marks and get plain text (`googleMarks`) | exact from the marks; guessed for Chirp, Studio and Journey |
| **Microsoft Azure** | `cognitiveservices/v1` in the key's region (asked for with the key), SSML naming the voice, `raw-24khz-16bit-mono-pcm`; Neural voices only | guessed, then put right from pauses |

**Guessed word times** (`CloudVoices.estimateWords`): the speech runs from its first
sound to its last (10 ms windows, a peak over 800), and each word takes a share by its
letters and digits, plus 2.5 for a comma, semicolon, colon or dash after it and 5 for a
full stop, question or exclamation. Until 2.11.0 these were handed on as if the engine had
reported them, and lit word by word. Since 2.11.0 they are marked as guesses
(`timingsEstimated`, and `estimated` in the kept sentence's JSON, `{"estimated": …,
"words": [...]}`; a sentence kept before is judged by its voice), never used as reported
times: reading aloud works the words out from the pauses in the speech (§4.7), and a long
stretch with no pause lights the sentence, not a word that may be off. Google's voices
with marks still light each word from them. OpenAI's screen tells the reader its words are
lit "a little less exactly than with other voices".

**Errors** are said for the reader: no credit or billing, the Google API not turned on for
the key's project, a key not accepted (for Azure, "for that region"), a voice the service
does not have, busy (429), or the service's own trouble (5xx). The last two, and no answer
at all, count as passing (§4.9).

**Cost** is shown, not charged by TomeVoice: about $4 to $30 for a million characters on
the cloud services (Google Standard $4, Neural2 and WaveNet $16, Chirp HD $30, Studio
$160; OpenAI $15, $30 with TTS-1 HD; Azure $15, HD $30), with free characters each month
at Google and Azure; ElevenLabs in its credits, 0.5 or 1 a character by model. Saving a
book as audio in a paid voice says what it may cost first (§4.12).

## 4.12 Saving as audio

A chapter, or a whole book, saved as a file (`export_audio.dart`, since 1.4.0). Every
sentence is made by `makeSentence`, the function the scheduler reads with, with the book's
voice, dialogue voice and character voices (`PlaybackScheduler.quoteVoiceAt`), speed, word
gap, pauses, loudness and pronunciations, or from the book's own narration for a book read
in it: what is saved is what is heard. The PCM goes to `AudioExport.kt` instead of the
player: AAC-LC at 64 kbps mono through `MediaCodec` into an MP4 that `MediaMuxer` writes
(an `.m4b` with a chapter mark per chapter in a `chpl` box, or an `.m4a` for a chapter),
or MP3 at the same rate through jump3r (LAME) with ID3v2.3 tags and `CHAP` frames. A `chpl`
box holds 255 marks, so a longer book is marked at every second or third chapter; one file
holds at most about 145 hours.

**WAV** (2.11.0): 16-bit PCM, mono, uncompressed, at the voice's own rate (the first
sentence's, not the nearest rate AAC and MP3 take). `WavWriter` (`AudioExport.kt`) writes
the samples after a 44-byte header and fills in its sizes at the end; `wav_chapters.dart`
then writes the tags as a `LIST`/`INFO` chunk (title, artist, album, genre; WAV has no
place players read a cover from) and, for a book, a `cue ` chunk with a point where each
chapter starts and a `LIST`/`adtl` chunk naming each point (`labl`). A WAV's sizes are 32
bits, so a file holds at most 4 GB (about 24 hours at 24,000 samples a second): the sheet
says so before a save that would be longer starts, and `WavWriter` stops one that grows
past it. A WAV is about 6 times the size of the MP3 at 24,000 samples a second.

The save runs in a foreground service and goes on with TomeVoice swiped away; a save that
stops part way leaves no file. The phone's speech engine has one progress listener, so a
save and reading aloud cannot run together: reading stops for a save when the reader
agrees. Before it starts, the sheet says how long and how large the file will be and, for
a paid voice, what it may cost: ElevenLabs bills each character the first time it is made,
and a cloud voice is priced at the dearest of those reading. The voice says what the
reader's pronunciations, regular-expression rules and skipped lines say, as it does
reading aloud.

## 4.13 The voice log

About → **Voice log** (2.6.1, `voice_log.dart`): for a reader whose voice lags, stops or
goes wrong to share. Off unless turned on; nothing is sent by the app, the reader shares
it as a text file. It notes how long each start took to be heard (Play, a skip, a change
of speed or voice), how long each sentence and each piece took to make against how long it
plays, how much was queued ahead when it was begun, each time the voice ran dry and for how
long, each restretch after a change of speed and each sentence stretched late (2.8.0), the
engine's errors and the script of the sentence, a natural voice giving way to the phone's,
each natural voice loaded and how long it took, what each speed test measured (2.6.2), the
player stalling, Android asking for memory back, and the phone's model, memory, 32 or 64
bits and battery saver. Never a book's words or title: a sentence is its length and the
alphabet it is written in. It is kept in the app's private storage, out of every backup.
