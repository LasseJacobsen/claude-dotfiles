#!/usr/bin/env bash
set -uo pipefail
input=$(cat)

# Fast path: every pattern below requires one of these tokens in the command.
# Skip jq + grep spawns when none of them appears in the input. DROP is matched
# in any case and without a following space: the DROP TABLE check ignores case,
# and in the JSON input a tab or newline after DROP appears as \t or \n.
case "$input" in
  *"rm "*|*"git push"*|*"git reset"*|*"chmod "*|*"curl "*|*[Dd][Rr][Oo][Pp]*|*":(){"*) ;;
  *) exit 0 ;;
esac

cmd=$(echo "$input" | jq -r '.tool_input.command // empty')
# jq on Windows writes each newline in the string as \r\n; restore the command.
cmd="${cmd//$'\r\n'/$'\n'}"
cmd="${cmd%$'\r'}"

decide() {
  local decision="$1" reason="$2"
  jq -cn --arg decision "$decision" --arg reason "$reason" \
    '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":$decision,"permissionDecisionReason":$reason}}'
  exit 0
}

# grep -E does not honor \s. The earlier version used (\s|$), which silently
# matched only the literal letter s or end-of-line, letting `rm -rf / extra`
# slip through. Use [[:space:]] uniformly.
deny_patterns=(
  'rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*[fF][a-zA-Z]*|-[a-zA-Z]*[fF][a-zA-Z]*[rR][a-zA-Z]*|--recursive[[:space:]]+--force|--force[[:space:]]+--recursive)[[:space:]]+/([[:space:]]|$)'
  'rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*[fF][a-zA-Z]*|-[a-zA-Z]*[fF][a-zA-Z]*[rR][a-zA-Z]*|--recursive[[:space:]]+--force|--force[[:space:]]+--recursive)[[:space:]]+~([[:space:]]|$)'
  'rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*[fF][a-zA-Z]*|-[a-zA-Z]*[fF][a-zA-Z]*[rR][a-zA-Z]*|--recursive[[:space:]]+--force|--force[[:space:]]+--recursive)[[:space:]]+\$HOME'
  'git[[:space:]]+push[[:space:]]+.*--force([[:space:]]|$)'
  'git[[:space:]]+push.*[[:space:]]-f([[:space:]]|$)'
  'git[[:space:]]+reset[[:space:]]+--hard[[:space:]]+origin'
  'chmod[[:space:]]+-R[[:space:]]+777'
  ':\(\)\{.*\|:&.*\};:'
  'curl[[:space:]].*\|[[:space:]]*(bash|sh|zsh)'
)

for p in "${deny_patterns[@]}"; do
  if echo "$cmd" | grep -qE "$p"; then
    decide deny "Blocked by safety policy: matches pattern /$p/"
  fi
done

# DROP TABLE: ask when every target is a story verification table, written as a
# literal sandbox.<eks_labja|lbuj>.<name>_<5-digit story>[_<suffix>], and the command
# does nothing but run those drops; deny otherwise. Pipeline stories create these
# tables and drop them after the PR merges. Bash =~ (not grep) so DROP and TABLE
# may sit on different lines.
nl=$'\n'
# SQL accepts whitespace and comments between DROP and TABLE.
sql_gap='([[:space:]]|/\*([^*]|\*+[^*/])*\*+/|--[^'"$nl"']*'"$nl"')+'
# Whole words only, so "drop tables" and "backdrop table" do not count. The last
# group is the character after TABLE; anything but whitespace there is a deny.
drop_table_re='(^|[^[:alnum:]_])drop'"$sql_gap"'table([^[:alnum:]_]|$)'
if_exists_re='^if[[:space:]]+exists[[:space:]]+'
# The target runs up to whitespace, a quote, a backslash, ; ( ) or a comma. A $ {
# or + inside it stays part of it and fails the name check below.
target_re='^[^[:space:];,()"'\''\\]*'
# The owner's sandbox schemas: the earlier login's and the current one's.
story_target_re='^(sandbox|`sandbox`)\.(eks_labja|`eks_labja`|lbuj|`lbuj`)\.([a-z0-9_]+|`[a-z0-9_]+`)$'
story_table_re='_[0-9]{5}(_[a-z0-9_]+)?$'

# The statement must reach the SQL engine as written, so it must start where a
# SQL runner takes its text. Each regex matches the text just before DROP.
story_drop_mark='@STORYDROP@'
sql_start_res=(
  '^[[:space:]]*$'                                       # the bare statement
  '\.sql\([[:space:]]*(\\?["'\''])+$'                    # spark.sql('...')
  '"statement"[[:space:]]*:[[:space:]]*\\?"$'            # statements API JSON body
  '<<.*'"$nl"'[[:blank:]]*$'                             # a heredoc line
  "$story_drop_mark"'[[:space:]]*;[[:space:]]*$'         # after an earlier story drop
)

# A -- comment right after the target is dropped before the checks below, so its
# words do not count as SQL. Only plain text counts as the comment: a quote, $,
# ; | > or the like ends it and stays in the command.
trailing_comment_re='^[[:blank:]]*--[[:alnum:][:blank:]_.,:/-]*'
# After the target, the statement must end: at ; or a newline, or at the end of
# the string literal with nothing glued on. A closing quote followed by + % . $
# or another quote means string concatenation or formatting; a comma (next
# argument or JSON field) does not.
statement_end_re='^[[:blank:]]*(;|'"$nl"'|$)'
literal_end_re='^[[:blank:]]*["'\'')\\]+([[:space:];,&]|$)'
glued_after_space_re='^[[:blank:]]*["'\'')\\]+[[:space:]]+[+%."'\'']'

# Outside the story drops, the command may not run other SQL that changes data,
# and may not pipe, redirect or expand anything that could rewrite the statement.
other_sql_re='(^|[^[:alnum:]_])(drop|truncate|delete|alter|update|merge|insert|create|replace|rename|restore|vacuum)([^[:alnum:]_]|$)'
shell_rewrite_re='[$|>`]|(^|[^<])<([^<]|$)'

drop_table_reason() {
  echo "DROP TABLE is allowed only on literal story tables sandbox.<eks_labja|lbuj>.<name>_<5-digit story>[_<suffix>], run on their own: $1"
}

rest="$cmd"
skeleton=""        # the command so far, each story drop replaced by the mark
story_targets=()
while true; do
  shopt -s nocasematch
  if ! [[ $rest =~ $drop_table_re ]]; then
    shopt -u nocasematch
    break
  fi
  match="${BASH_REMATCH[0]}"
  after_table="${BASH_REMATCH[-1]}"
  before="${rest%%"$match"*}${BASH_REMATCH[1]}"
  rest="${rest#*"$match"}"
  [[ $rest =~ $if_exists_re ]] && rest="${rest:${#BASH_REMATCH[0]}}"
  shopt -u nocasematch

  [[ $after_table =~ ^[[:space:]]$ ]] || decide deny "$(drop_table_reason "cannot parse the statement")"
  [[ $rest =~ $target_re ]]
  target="${BASH_REMATCH[0]}"
  rest="${rest:${#target}}"
  [[ -n "$target" ]] || decide deny "$(drop_table_reason "cannot parse the target")"

  [[ $target =~ $story_target_re ]] || decide deny "$(drop_table_reason "$target is not in sandbox.eks_labja or sandbox.lbuj, or not a literal name")"
  table="${BASH_REMATCH[3]//\`/}"
  [[ $table =~ $story_table_re ]] || decide deny "$(drop_table_reason "$target has no story number")"

  sql_start=false
  for re in "${sql_start_res[@]}"; do
    if [[ "$skeleton$before" =~ $re ]]; then sql_start=true; break; fi
  done
  $sql_start || decide deny "$(drop_table_reason "the statement with $target is not passed straight to a SQL runner")"

  [[ $rest =~ $trailing_comment_re ]] && rest="${rest:${#BASH_REMATCH[0]}}"
  if ! [[ $rest =~ $statement_end_re ]]; then
    [[ $rest =~ $literal_end_re ]] && ! [[ $rest =~ $glued_after_space_re ]] \
      || decide deny "$(drop_table_reason "$target is followed by more text (concatenation?)")"
  fi
  story_targets+=("$target")
  skeleton+="$before$story_drop_mark"
done

(( ${#story_targets[@]} > 0 )) || exit 0
skeleton+="$rest"

shopt -s nocasematch
if [[ $skeleton =~ $other_sql_re ]]; then
  decide deny "$(drop_table_reason "the command also runs ${BASH_REMATCH[2]}")"
fi
shopt -u nocasematch
if [[ $skeleton =~ $shell_rewrite_re ]]; then
  decide deny "$(drop_table_reason "the command pipes, redirects or expands (${BASH_REMATCH[0]}), which could change the statement")"
fi

decide ask "DROP TABLE on story verification table(s): ${story_targets[*]}. Confirm the PR has merged."
