# Security

## Which versions

Only the latest release gets fixes. It is at the top of
[CHANGELOG.md](../CHANGELOG.md) and on [Releases](https://github.com/Sayandeep1013/TomeVoice/releases).

## Reporting a problem

Please do not open a public issue for a security problem. Instead:

- **On GitHub:** [report a vulnerability privately](https://github.com/Sayandeep1013/TomeVoice/security/advisories/new)
  from the Security tab; or
- **By email:** support@nofilterr.in.

Say what an attacker could do, which version you tried, and the steps or a file that shows
it. You will hear back within a week. Once a fix is released, the advisory is made public
and you are thanked in it, unless you would rather not be named.

## What counts

TomeVoice has no server and no account, so its risks are on the phone. Most welcome:

- a way for another app, a book file, a web page or a web-novel source to read the
  reader's keys (AI and voices), books or notes;
- a web-novel source escaping its sandbox (sources run in QuickJS);
- a book or comic file that makes the app run code, or write outside its own folders;
- keys ending up in a backup, a sync folder, a log or a problem report;
- anything sent to a service the reader did not choose.

Not counted: problems that need a rooted phone or someone already holding the unlocked
phone, and the reader's own choice to send text to an AI or a voice service on their own
key.
