//! Unified `nova` CLI for NOVA desktop companion.

mod client;
mod commands;
mod doctor;

fn print_help() {
    println!(
        "nova v{} — Unified NOVA Desktop CLI

USAGE:
  nova [--json] <command> [args...]

COMMANDS:
  doctor                  Run 10-point health & safety diagnostics
  status                  Show live daemon, shell, audio, theme & recorder status
  capture [mode]          region|window|screen|annotate <path>|cancel|--direct
  record [action]         status|start [opts]|stop (native VA-API MP4 + AAC)
  lock [action]           now|status|standby
  overview [action]       toggle|open|close (3x3 Workspace Grid)
  wallpaper [action]      open|next|prev|close|status|list|rescan|set <path>
  theme [action]          status|auto|preset <color>
  wakeword [action]       status|on|off|restart
  logs [source] [-n N]    daemon|shell|errors
  reload [target]         daemon|shell|all
  test [suite]            quick|lint|features|perf|security|resilience|lock|all

FLAGS:
  --json                  Output machine-readable JSON where supported
  -h, --help              Show this help message
  -V, --version           Show version",
        env!("CARGO_PKG_VERSION")
    );
}

#[derive(Debug, PartialEq, Eq)]
struct ParsedArgs {
    json: bool,
    help: bool,
    version: bool,
    command: String,
    rest: Vec<String>,
}

fn parse_cli(raw: &[String]) -> ParsedArgs {
    let mut json = false;
    let mut help = false;
    let mut version = false;
    let mut command = String::new();
    let mut rest = Vec::new();
    for arg in raw {
        if command.is_empty() {
            match arg.as_str() {
                "--json" => json = true,
                "-h" | "--help" => help = true,
                "-V" | "--version" => version = true,
                _ => command = arg.clone(),
            }
        } else if arg == "--json" {
            json = true;
        } else if arg == "-h" || arg == "--help" {
            help = true;
        } else {
            rest.push(arg.clone());
        }
    }
    ParsedArgs {
        json,
        help,
        version,
        command,
        rest,
    }
}

fn main() {
    let raw: Vec<String> = std::env::args().skip(1).collect();
    let parsed = parse_cli(&raw);

    if parsed.version {
        println!("nova {}", env!("CARGO_PKG_VERSION"));
        return;
    }
    if parsed.help || parsed.command.is_empty() {
        print_help();
        return;
    }

    let code = match parsed.command.as_str() {
        "doctor" => doctor::cmd_doctor(parsed.json),
        "status" => doctor::cmd_status(parsed.json),
        "capture" => commands::cmd_capture(&parsed.rest, parsed.json),
        "record" => commands::cmd_record(&parsed.rest, parsed.json),
        "lock" => commands::cmd_lock(&parsed.rest, parsed.json),
        "overview" => commands::cmd_overview(&parsed.rest),
        "wallpaper" => commands::cmd_wallpaper(&parsed.rest, parsed.json),
        "theme" => commands::cmd_theme(&parsed.rest, parsed.json),
        "wakeword" => commands::cmd_wakeword(&parsed.rest, parsed.json),
        "logs" => commands::cmd_logs(&parsed.rest),
        "reload" => commands::cmd_reload(&parsed.rest),
        "test" => commands::cmd_test(&parsed.rest),
        other => {
            eprintln!("error: unknown command '{other}'. Run 'nova --help'.");
            2
        }
    };
    if code != 0 {
        std::process::exit(code);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(items: &[&str]) -> Vec<String> {
        items.iter().map(|x| (*x).to_string()).collect()
    }

    #[test]
    fn parses_cli_flags_before_and_after_command() {
        let p = parse_cli(&s(&["doctor", "--json"]));
        assert!(p.json && !p.help && !p.version);
        assert_eq!(p.command, "doctor");
        assert!(p.rest.is_empty());

        let p2 = parse_cli(&s(&["--json", "record", "start", "--fps", "30"]));
        assert!(p2.json);
        assert_eq!(p2.command, "record");
        assert_eq!(p2.rest, s(&["start", "--fps", "30"]));

        let p3 = parse_cli(&s(&["-V"]));
        assert!(p3.version);

        let p4 = parse_cli(&s(&["theme", "preset", "mauve"]));
        assert_eq!(p4.command, "theme");
        assert_eq!(p4.rest, s(&["preset", "mauve"]));
    }
}
