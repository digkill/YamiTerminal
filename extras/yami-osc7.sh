# Source from an interactive remote Bash or zsh shell which does not already send OSC 7.
case $- in *i*) ;; *) return ;; esac

_yami_report_cwd() {
    local previous_status=$?
    if [[ ${_yami_last_directory-} != "$PWD" ]]; then
        local LC_ALL=C remaining="$PWD" encoded='' ch escape host
        host=${HOSTNAME:-${HOST:-}}
        case "$host" in *[!a-zA-Z0-9._-]*) host='' ;; esac
        while [[ -n "$remaining" ]]; do
            ch=${remaining:0:1}
            remaining=${remaining:1}
            case "$ch" in
                [a-zA-Z0-9/._~-]) encoded+="$ch" ;;
                *) printf -v escape '%02X' "'$ch"; encoded+="%${escape: -2}" ;;
            esac
        done
        printf '\033]7;file://%s%s\033\\' "$host" "$encoded"
        _yami_last_directory=$PWD
    fi
    if [[ -n ${BASH_VERSION-} ]]; then return "$previous_status"; fi
    return 0
}

if [[ -n ${ZSH_VERSION-} ]]; then
    autoload -Uz add-zsh-hook
    add-zsh-hook precmd _yami_report_cwd
elif [[ -n ${BASH_VERSION-} ]]; then
    # Change only the first entry if PROMPT_COMMAND is an array.
    case ${PROMPT_COMMAND-} in
        *'_yami_report_cwd'*) ;;
        *) PROMPT_COMMAND='_yami_report_cwd'$'\n'"${PROMPT_COMMAND-}" ;;
    esac
fi
