# shellcheck shell=sh
# Emit one literal shell word for use in a generated command.
shell_quote() (
    word=$1
    printf "'"
    while [ "${word#*\'}" != "$word" ]; do
        printf '%s%s' "${word%%\'*}" "'\\''"
        word=${word#*\'}
    done
    printf "%s'" "$word"
)
