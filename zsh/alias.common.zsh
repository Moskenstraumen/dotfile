# Aliases and functions that hold on every machine.
# Anything environment-specific belongs in alias.local.zsh or alias.remote.zsh.

alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

alias src='source ~/.zshrc; curl -s ipinfo.io'

# Force HTTP/1.1 in Go so a half-open proxied H2 connection cannot stall agy.
alias agy='GODEBUG=http2client=0 agy'
