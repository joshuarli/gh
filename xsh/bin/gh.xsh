##! Pure XSH gh: the GH0 slice of the fleet's GitHub CLI.

use api_cmd
use auth_cmd

const USAGE = "usage: gh {api,auth} [ARGS...]"

proc main(...argv: List[Str]) [env, fs, io, process, net, time, error] {
  if argv.is_empty() {
    eprint $USAGE
    exit 1
  }
  let command = argv[0]
  if command == "-h" or command == "--help" or command == "help" {
    print $USAGE
    exit 0
  }
  if command == "api" {
    exit api_cmd.run_command(argv[1..])
  }
  if command == "auth" {
    if argv.len() < 2 {
      eprint "gh auth requires a subcommand: token or status"
      exit 1
    }
    let subcommand = argv[1]
    if subcommand == "token" {
      exit auth_cmd.token_command(argv[2..])
    }
    if subcommand == "status" {
      exit auth_cmd.status_command(argv[2..])
    }
    eprint f"unknown command \"auth {subcommand}\" for \"gh\""
    exit 1
  }
  eprint f"unknown command \"{command}\" for \"gh\""
  exit 1
}
