// Pitch in the listen sheet's Fine-tune: only the phone's own voices take
// it. A natural, ElevenLabs or cloud voice speaks at its own pitch, so no
// slider is offered for it that would do nothing.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/listen_sheet.dart';

void main() {
  test("only the phone's own voices take a pitch", () {
    expect(takesPitch('en-us-x-iol-local'), isTrue);
    expect(takesPitch('en-GB-language'), isTrue);
    expect(takesPitch('neural:en_US-amy-medium'), isFalse);
    expect(takesPitch('eleven:21m00Tcm4TlvDq8ikWAM'), isFalse);
    expect(takesPitch('cloud:openai:nova'), isFalse);
    expect(takesPitch('cloud:google:en-GB-Neural2-A'), isFalse);
    expect(takesPitch('cloud:azure:en-US-AvaMultilingualNeural'), isFalse);
  });
}
