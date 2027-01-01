# Start zsh-vi-mode in insert mode
ZVM_LINE_INIT_MODE=i
# Immediately initialize the script
ZVM_INIT_MODE=sourcing

# zsh-vi-mode takes over zle-line-init and zle-line-finish with wrappers that
# call the previous widget, which is add-zle-hook-widget's dispatcher. The next
# add-zle-hook-widget call on either hook then registers the wrapper with that
# same dispatcher, and the two call each other until FUNCNEST is reached.
# Registering zsh-vi-mode's functions as regular hook widgets keeps the
# dispatcher in place, so hooks can still be added after the plugin loads.
function _zvm_use_zle_hooks {
    autoload -Uz add-zle-hook-widget
    local hook
    for hook in line-init line-finish; do
        zle -D zle-$hook
        add-zle-hook-widget $hook zvm_zle-$hook
    done
}
zvm_after_init_commands+=(_zvm_use_zle_hooks)
