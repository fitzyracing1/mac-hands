public enum MacHands {
    public static let version = "0.1.0"

    public static let usage = """
    machands \(version) - let a script (or an assistant) drive this Mac's mouse, keyboard and screen.

    All coordinates are global screen POINTS, origin at the top-left of the main
    display (the same space CGEvent and `machands cursor` use).

    USAGE
      machands check [--strict]            Report Accessibility + Screen Recording permission (JSON).
                                           --strict: exit 3 if either is missing.
      machands request                     Trigger both macOS permission prompts.
      machands screenshot <path> [--max 1600] [--display N] [--cursor]
                                           Capture display N (0 = main) to PNG/JPEG, downscaled so the
                                           longest side is <= --max px (0 = native). Prints the scale and
                                           how to map image pixels back to screen points.
      machands map <ix> <iy> --meta <screenshot.json>
                                           Convert an image pixel to screen points using the JSON that
                                           `screenshot` wrote next to the image (<path>.json).
      machands displays                    List displays with their bounds in points and backing scale.
      machands move <x> <y>                Move the pointer.
      machands click <x> <y> [--right] [--double] [--middle]
                                           Click at a point (left by default).
      machands down <x> <y> [--right] / machands up <x> <y> [--right]
                                           Press / release a mouse button.
      machands drag <x1> <y1> <x2> <y2> [--steps 20] [--right]
                                           Press at (x1,y1), move to (x2,y2), release.
      machands scroll <dx> <dy> [--lines]  Scroll by pixels (or --lines). Positive dy scrolls up,
                                           negative dy scrolls down; positive dx scrolls left.
      machands type <text> [--delay ms]    Type unicode text; \\n and \\t become Return/Tab key presses.
                                           Put `--` before text that starts with "-".
      machands key <chord> [<chord>...] [--delay ms]
                                           Press key chords, e.g. cmd+shift+4, return, tab, esc, up,
                                           space, delete, ctrl+c, cmd+tab.
      machands windows [--all]             List on-screen windows: app, pid, title, bounds (JSON).
      machands focus <AppName|bundle.id>   Bring an app to the front (launches it if not running).
      machands frontmost                   Print the frontmost app.
      machands cursor                      Print the pointer position.
      machands sleep <seconds>             Pause (handy between chained commands).
      machands --version | --help

    Exit codes: 0 ok, 1 runtime failure, 2 usage error, 3 permission missing.
    """
}
