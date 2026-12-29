// Pangrupa — `--help` text for the headless CLI. Plain text, one screen each.

import Foundation

enum Help {
    static let root = """
        \(PangrupaProduct.name) \(PangrupaProduct.version) — headless CLI

        USAGE
          pangrupa-cli <command> [options]

        COMMANDS
          run <script.pgs>        Build a modelling script and export the model
          ask "<prompt>"          One full chat turn, using the in-app settings
          profile <file.stl>      Analyse an STL: stats plus the prompt block
          render <part>           Render a PNG preview of a script or an STL
          sessions                List the parts in the workspace store
          show <session-id>       Print one part: messages, script, artifacts
          settings                Show or change the saved settings
          doctor                  Versions, paths, configuration state

        GLOBAL
          -h, --help              Show this help (also on every command)
          -V, --version           Print the version

        Settings live in the app's settings file (see `pangrupa-cli doctor`),
        editable in the app's Settings screen or with `settings set`. No
        environment file is read or required; `PANGRUPA_API_KEY` and
        `PANGRUPA_DATA_DIR` are optional developer conveniences only.

        Run `pangrupa-cli <command> --help` for the options of one command.
        """

    static let run = """
        pangrupa-cli run — build one modelling script and export the model

        USAGE
          pangrupa-cli run <script.pgs> [--out DIR] [--name NAME]
          pangrupa-cli run --stdin [NAME] [--out DIR] [--name NAME]

        Runs the script through the same engine the app uses and writes the four
        artifacts into DIR (the current directory by default):

          model.stl   binary STL      (3D printing, slicers)
          model.step  STEP AP214      (CAD)
          model.glb   glTF binary     (viewers, the web)
          model.3mf   3MF package     (modern 3D-printing slicers)
          model.pgs   the script itself

        OPTIONS
          --out DIR     Directory for the artifacts (default: .)
          --name NAME   Label for the part in the output (default: the script name)
          --stdin       Read the script from standard input
          --json        Print the result as JSON
          -h, --help    Show this help

        EXIT
          0  the model was built
          1  the script failed the static check or the run
          2  the command line was wrong

        EXAMPLE
          pangrupa-cli run examples/scandi-nightstand.pgs --out build/
        """

    static let ask = """
        pangrupa-cli ask — one full chat turn, exactly like the app

        USAGE
          pangrupa-cli ask "<prompt>" [--out DIR] [--session ID | --new]

        Runs a complete turn through the workspace: the model is asked with the
        saved settings, the returned script is checked, built by the engine,
        repaired if it fails, and persisted with its artifacts. Prints the reply,
        the script, the mesh stats and the artifact paths.

        OPTIONS
          --out DIR        Copy the artifacts into DIR as model.stl/.step/.glb/.3mf/.pgs
          --session ID     Continue an existing part (see `pangrupa-cli sessions`)
          --new            Start a new part (the default)
          --offline-demo   Deterministic local turn: no network, no API key. The
                           built-in sample script is echoed as if from the model
                           and built by the real engine.
          --verbose        Print the turn's stage events to stderr
          --json           Print the turn result as JSON: session_id, ok, reply,
                           code, error, error_detail, repaired, repair_rounds,
                           code_missing, triangles, bbox_mm, volume_mm3, guides,
                           model_id (the model folder's name), files (absolute
                           paths: stl, step, glb, 3mf, pgs), artifacts (model_id,
                           stl, step, glb, 3mf, script) and meta (model, vision,
                           llm_ms, exec_ms)
          -h, --help       Show this help

        The turn needs an API key: set it in the app's Settings screen (or with
        `pangrupa-cli settings set apiKey -`). `--offline-demo` needs none.

        EXIT
          1  the turn finished without a model, or the provider refused
          2  the command line was wrong

        EXAMPLE
          pangrupa-cli ask "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm" --out build/
          pangrupa-cli ask "a Canon EF to Fujifilm X lens mount adapter" --offline-demo
        """

    static let profile = """
        pangrupa-cli profile — analyse an STL the way an uploaded mesh is analysed

        USAGE
          pangrupa-cli profile <file.stl> [--json]

        Loads the STL, runs the mesh analyzer (stats, cross-sections and the four
        orthographic renders) and prints the stats plus the exact prompt block the
        model receives for an uploaded mesh.

        OPTIONS
          --json        Print the raw mesh profile JSON (stats, sections, renders)
          -h, --help    Show this help

        EXAMPLE
          pangrupa-cli profile build/model.stl
        """

    static let render = """
        pangrupa-cli render — render a model to a PNG

        USAGE
          pangrupa-cli render <script.pgs|file.stl> --out preview.png [options]

        Renders a Pangrupa Modeling Script (executed first) or a binary STL with
        the same CPU rasteriser the 3D viewport uses.

        OPTIONS
          --out FILE       PNG to write (required)
          --width N        Image width in pixels (default: 900)
          --height N       Image height in pixels (default: 675)
          --azimuth DEG    Camera azimuth around +Z, 0 = on +X (default: 35)
          --elevation DEG  Camera elevation from the XY plane (default: 25)
          --zoom Z         1 fits the model, > 1 zooms in (default: 1)
          --ortho DIR      Also write front.png, top.png, right.png and iso.png
                           (the four analysis views) into DIR
          -h, --help       Show this help

        EXAMPLE
          pangrupa-cli render examples/scandi-nightstand.pgs --out preview.png --ortho views/
        """

    static let sessions = """
        pangrupa-cli sessions — list the parts in the workspace store

        USAGE
          pangrupa-cli sessions [--json]

        Prints every part of this workspace, newest first: id, last update, number
        of messages, the newest model's geometry and the title.

        OPTIONS
          --json        Print the list as JSON
          -h, --help    Show this help
        """

    static let show = """
        pangrupa-cli show — print one part

        USAGE
          pangrupa-cli show <session-id> [--json]

        Prints the part's title and timestamps, every message (with the script it
        produced) and the newest model's stats and artifact paths.

        OPTIONS
          --json        Print the part as JSON: session, messages, model, and the
                        same model_id / files / artifacts block `ask --json`
                        prints
          -h, --help    Show this help
        """

    static let settings = """
        pangrupa-cli settings — read or change the saved settings

        USAGE
          pangrupa-cli settings [show] [--json]
          pangrupa-cli settings set <key> <value>
          pangrupa-cli settings migrate --yes

        Shows the settings file the app uses. `set` changes one field, validates
        the whole document with the app's own rules and only then writes it back,
        so the app picks the change up on its next turn.

        KEYS
          provider             openai | openai-responses | anthropic | acp
          baseURL              endpoint override (empty = the provider default)
          apiKey               use - to read from stdin into secure storage; empty clears it
                               Use PANGRUPA_API_KEY for a process-only key instead.
          textModel            primary model id — used for every turn
          visionModel          separate model for turns with images; setting one
                               different from textModel enables it, empty disables
          separateVisionModel  true | false — opt in to a separate vision model
          timeoutSeconds       per-request timeout
          maxTokens            max output tokens per request
          repairMaxRounds      automatic fix attempts per turn
          turnBudgetSeconds    whole-turn budget for repairs
          execTimeoutSeconds   engine timeout per execution
          maxSTLMB             largest STL the app will attach
          acpAgent             id of the ACP agent profile to run (alias of
                               acpAgentId; the profiles themselves are added and
                               edited in the app's Settings screen)

        The `acp` provider runs any Agent Client Protocol server: no API key and
        no base URL, just the agent profile picked with `acpAgent`. `settings
        show` lists the saved profiles read-only.

        OPTIONS
          --json        Print the settings as JSON (the API key is masked)
          -h, --help    Show this help

        EXAMPLES
          pangrupa-cli settings show
          pangrupa-cli settings set provider anthropic
          pangrupa-cli settings set textModel claude-sonnet-4-5
          pangrupa-cli settings set visionModel claude-sonnet-4-5
          pangrupa-cli settings set separateVisionModel false
          pangrupa-cli settings set provider acp
          pangrupa-cli settings set acpAgent antigravity
        """

    static let doctor = """
        pangrupa-cli doctor — versions, paths and configuration state

        USAGE
          pangrupa-cli doctor [--json]

        Prints where Pangrupa keeps its settings and data, whether the settings
        file and an API key exist (the key itself is never printed), the provider
        and models in use, and the modelling-script limits. With the `acp`
        provider it also prints the active agent profile (name, id, command,
        model) instead of an API key.

        OPTIONS
          --json        Print the report as JSON
          -h, --help    Show this help
        """
}
