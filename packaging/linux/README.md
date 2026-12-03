# Graven for Linux: test build

64-bit x86 Linux with glibc 2.39 or later (Ubuntu 24.04, Debian 13, Fedora 40 and later), X11 or Wayland. Nothing is installed: unpack anywhere and run.

| File | What it is |
|---|---|
| `graven-gui` | the editor |
| `graven` | the command line tool (export to SVG and 3MF) |
| `graven-fab` | STEP output through OCCT |
| `graven-fonts` | the font search tool |
| `fonts/` | the fonts Graven uses for text and math (keep it beside the programs) |
| `examples/` | example projects, each a folder with its project file (`graven-project.toml`), parts and files |

```sh
./graven-gui examples/hp15c/hp15c.graven
./graven export examples/hp15c/hp15c.graven hp15c.svg
./graven export examples/pc-keyboard/pc-keyboard.graven keyboard.3mf
```

Run `graven-gui` from a terminal when testing, so its messages can be copied into a report.
