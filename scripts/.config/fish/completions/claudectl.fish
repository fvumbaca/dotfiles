set -l commands list start clone attach stop restart update use

complete -c claudectl -f
complete -c claudectl -s H -l host -x -a '(__fish_print_hostnames)' -d 'SSH host'
complete -c claudectl -s h -l help -d 'Show help'

complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a list -d 'Show instances'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a start -d 'Start an instance'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a clone -d 'Start an instance from a git repo'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a attach -d 'Open an instance'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a stop -d 'Stop instances'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a restart -d 'Restart instances'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a update -d 'Update Claude Code on the server'
complete -c claudectl -n "not __fish_seen_subcommand_from $commands" -a use -d 'Save the default host'

complete -c claudectl -n '__fish_seen_subcommand_from start' -s d -l dir -x -d 'Directory on the server'
complete -c claudectl -n '__fish_seen_subcommand_from start clone' -s r -l resume -x -d 'Conversation id'
complete -c claudectl -n '__fish_seen_subcommand_from start clone' -s a -l attach -d 'Attach once started'
complete -c claudectl -n '__fish_seen_subcommand_from start clone' -l no-remote-control -d 'Turn off remote control'
complete -c claudectl -n '__fish_seen_subcommand_from stop restart' -s a -l all -d 'All instances'
complete -c claudectl -n '__fish_seen_subcommand_from update' -l restart -d 'Restart outdated instances'
complete -c claudectl -n '__fish_seen_subcommand_from use' -a '(__fish_print_hostnames)'
