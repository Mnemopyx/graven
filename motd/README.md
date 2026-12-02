# Messages of the day

The start screen shows `motd/<version>.md` for the running version of Graven, fetched at most once a day from this folder on the default branch and cached on each machine (see `apps/gui/motd.zig`). A `# ` line is a heading; a blank line ends a paragraph. Write the file for a version before it is released; edit it later to send news to everyone running that version.

The message is written in US English. Where a language says it differently, a whole message of its own sits beside it: `motd/<version>.en-001.md` for British and Commonwealth spelling (en-GB, en-AU, en-NZ, en-IE, en-IN, en-ZA, and en-CA too), `motd/<version>.en-CA.md` only where Canadian English differs again. Graven tries the interface language's chain in order (for en-GB: `.en-GB.md`, `.en-001.md`, then `.md`) and shows the first that exists, so a message with no spelling differences needs no other file. Write whole messages, never word swaps.
