# Graven for Linux: test build

64-bit x86 Linux with glibc 2.28 or later (RHEL/Alma/Rocky 8, Debian 10, Ubuntu 18.10, Fedora 29 and later), X11 or Wayland. Nothing is installed: unpack anywhere and run.

| File | What it is |
|---|---|
| `graven-gui` | the editor |
| `graven` | the command line tool (export to SVG and 3MF) |
| `graven-fab` | STEP output through OCCT |
| `graven-fonts` | the font search tool |
| `fonts/` | the fonts Graven uses for text and math (keep it beside the programs) |
| `examples/` | example parts (read-only), with their fonts, keycap models and images |

```sh
./graven-gui examples/hp15c.graven
./graven export examples/hp15c.graven hp15c.svg
./graven export examples/pc-keyboard.graven keyboard.3mf
```

Run `graven-gui` from a terminal when testing, so its messages can be copied into a report.
