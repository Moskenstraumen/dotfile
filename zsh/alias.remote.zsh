# Login and compute nodes only.

if (( $+commands[nvim] )); then
  alias vi='nvim'
  alias vim='nvim'
else
  alias vi='vim'
fi
