#!/bin/bash
# Self-check for the statusline.sh next to this file. Run: bash statusline.test.sh
SL=${SL:-$(dirname "$0")/statusline.sh}
export LC_ALL=C.UTF-8
ESC=$'\e'
T=$(mktemp -d) && trap 'rm -rf "$T"' EXIT
FAILS=0 ALL_OUT=

t() { TN=$1; export XDG_RUNTIME_DIR=$(mktemp -d -p "$T") CLAUDE_CONFIG_DIR=$(mktemp -d -p "$T"); unset COLUMNS; }
pass() { echo "PASS $TN"; }
fail() { echo "FAIL $TN: $*"; FAILS=$((FAILS + 1)); }
eq() { [[ $1 == "$2" ]] && pass || fail "got [$1] want [$2]"; }
has() { [[ $1 == *"$2"* ]] && pass || fail "[$1] lacks [$2]"; }
lacks() { [[ $1 != *"$2"* ]] && pass || fail "[$1] has [$2]"; }

# run <stdin>: sets OUT ERR RC PLAIN R1 R2
run() {
    OUT=$(printf '%s' "$1" | "$SL" 2>"$T/err"); RC=$?
    ERR=$(<"$T/err"); ALL_OUT+=$OUT$'\n'
    PLAIN=$(sed -E 's/\x1b\[[0-9;]*m//g' <<<"$OUT")
    R1=${PLAIN%%$'\n'*}; R2=; [[ $PLAIN == *$'\n'* ]] && R2=${PLAIN#*$'\n'}
}
# fx <jq expr>: fixture JSON; $now and $dir are bound
fx() { jq -nc --argjson now "$EPOCHSECONDS" --arg dir "${DIR:-/}" "$1"; }

NORMAL='{session_id:"s1", model:{display_name:"Opus"}, effort:{level:"xhigh"},
  workspace:{current_dir:$dir}, cost:{total_lines_added:156, total_lines_removed:23},
  context_window:{used_percentage:46, total_input_tokens:184378, context_window_size:1000000},
  rate_limits:{five_hour:{used_percentage:38, resets_at:($now+8010)}, seven_day:{used_percentage:30, resets_at:($now+300000)}},
  prompt_cache:{warm:true, caching_observed:true, ttl:"1h", expires_at:($now+3000)}}'
ALERT="$NORMAL"' | .context_window.used_percentage=79 | .context_window.total_input_tokens=316000
  | .rate_limits.five_hour={used_percentage:88, resets_at:($now+6030)}
  | .rate_limits.seven_day={used_percentage:81, resets_at:($now+185000)}
  | .prompt_cache.expires_at=($now+390)'

# ---- row 1: budget ----
t normal; run "$(fx "$NORMAL")"
eq "$R1" "ctx ████▋      46% 184k │ 5h 38% ⇣17 2h13m"

t alert; run "$(fx "$ALERT")"
eq "$R1" "ctx ███████▉   79% 316k │ 5h 88% ⇡22 1h40m │ 7d 81% ⇡12 │ cache cold in 6m"
t alert_red; has "$OUT" "${ESC}[1;91m88%"

t bare_payload; run "$(fx '{session_id:"s1", model:{display_name:"Opus"}, workspace:{current_dir:$dir}, context_window:{used_percentage:null, total_input_tokens:0}}')"
eq "$R1" "ctx            0% 0k"
t bare_no_dash; lacks "$R1" " - "

t early_window; run "$(fx "$NORMAL"' | .rate_limits.five_hour={used_percentage:3, resets_at:($now+17900)}')"
has "$R1" "5h 3%"
t early_countdown; has "$R1" "4h58m"
t early_no_up; lacks "$R1" "⇡"
t early_no_down; lacks "$R1" "⇣"

t expired_window; run "$(fx "$NORMAL"' | .rate_limits.five_hour={used_percentage:38, resets_at:($now-10)}')"
eq "$R1" "ctx ████▋      46% 184k │ 5h 38%"

t cold_cache; run "$(fx "$NORMAL"' | .prompt_cache.warm=false | .prompt_cache.expires_at=null')"
has "$R1" "cache cold"
t cold_cache_no_in; lacks "$R1" "cold in"

t bar_no_gap; run "$(fx "$NORMAL")"
has "$OUT" "${ESC}[100m████▋     ${ESC}[0m"
t under_a_minute; run "$(fx "$NORMAL"' | .rate_limits.five_hour.resets_at=($now+40)')"
has "$R1" "<1m"

# ---- plans: every quota shape Claude Code documents ----
t plan_no_5h; run "$(fx "$NORMAL"' | del(.rate_limits.five_hour)')" # just after a reset, and some Ultra accounts (#115892)
eq "$R1" "ctx ████▋      46% 184k │ 7d 30% ⇣20"
t plan_no_5h_narrow; export COLUMNS=30; run "$(fx "$NORMAL"' | del(.rate_limits.five_hour)')"
has "$R1" "7d 30%"
t plan_gateway; run "$(fx "$NORMAL"' | .rate_limits={spend_limit:{used_percentage:63.4, resets_at:($now+900000)}}')"
eq "$R1" "ctx ████▋      46% 184k │ spend 63%"
t plan_gateway_over; run "$(fx "$NORMAL"' | .rate_limits={spend_limit:{used_percentage:104, resets_at:($now+900000)}}')"
has "$OUT" "${ESC}[1;91m104%"
t plan_api_key; run "$(fx "$NORMAL"' | del(.rate_limits) | .prompt_cache.ttl="5m" | .prompt_cache.expires_at=($now+290)')"
eq "$R1" "ctx ████▋      46% 184k" # a 5-minute cache is always under 10 minutes: no permanent warning
t plan_5m_cache; run "$(fx "$NORMAL"' | .prompt_cache.ttl="5m" | .prompt_cache.expires_at=($now+100)')"
has "$R1" "cache cold in 1m"

t effort_ctrl; run "$(fx "$NORMAL"' | .effort.level="x\u001b[38;5;196mRED"')"
lacks "$OUT" "${ESC}[38"
t empty_stdin; run ''
eq "$RC/$ERR/$R1/$R2" "0//ctx            0% 0k/"
t empty_no_stray_files; eq "$(ls -A "$XDG_RUNTIME_DIR/claude-statusline" 2>/dev/null)" ""
t no_jq; OUT=$(PATH=$T "$SL" 2>&1 <<<"$(fx "$NORMAL")"); has "$?$OUT" "0status line: install jq"
t malformed; run 'not json'
eq "$RC/$ERR" "0/"
t malformed_output; [[ -n $OUT ]] && pass || fail "empty output"

t palette_only
re="${ESC}\[([0-9]*;)*(30|90|38|48)[;m]"
[[ $ALL_OUT =~ $re ]] && fail "found ${BASH_REMATCH[0]@Q}" || pass

# ---- row 2: location, git cache, width ----
mkrepo() { # dir branch n_untracked
    mkdir -p "$1" && git -C "$1" init -q -b "$2" && for ((i = 0; i < $3; i++)); do : >"$1/f$i"; done
}
ms() { echo $(( (${EPOCHREALTIME/./} - ${1/./}) / 1000 )); } # ms since an EPOCHREALTIME stamp
ICON=$'\uf418'
DIR=$T/my-app; mkrepo "$DIR" main 3

t row2_normal; run "$(fx "$NORMAL")"
eq "$R2" "my-app $ICON main ●3 +156 -23 │ Opus xhigh"

t worktree; run "$(fx "$NORMAL"' | .workspace.git_worktree="auth-fix"')"
has "$R2" "│ wt:auth-fix │"

t ponytail_ultra; echo ultra >"$CLAUDE_CONFIG_DIR/.ponytail-active"; run "$(fx "$NORMAL")"
[[ $R2 == *"[PONYTAIL:ULTRA]" ]] && pass || fail "[$R2]"
t ponytail_full; echo full >"$CLAUDE_CONFIG_DIR/.ponytail-active"; run "$(fx "$NORMAL")"
[[ $R2 == *"│ [PONYTAIL]" ]] && pass || fail "[$R2]"
t ponytail_off; run "$(fx "$NORMAL")"
lacks "$R2" "PONYTAIL"

t nongit_ctrl; BAD=$T/x$'\e'"[31mevil"; mkdir -p "$BAD"
run "$(DIR=$BAD fx "$NORMAL")"
lacks "$OUT" $'\e[31mevil'
t nongit_no_branch; lacks "$R2" "$ICON"

t narrow; export COLUMNS=40; run "$(fx "$ALERT")"
eq "$R1" "ctx 79% 316k │ 5h 88% ⇡22 1h40m"
t narrow_width; w1=${#R1} w2=${#R2}; ((w1 <= 36 && w2 <= 36)) && pass || fail "widths $w1/$w2 [$R2]"
t narrow_keeps_branch; has "$R2" "$ICON main"

t narrow_nongit; export COLUMNS=30; mkdir -p "$T/averyveryverylongfoldername-not-a-repo"
run "$(DIR=$T/averyveryverylongfoldername-not-a-repo fx "$NORMAL")"
has "$R2" "averyvery"
t zero_padded_columns; export COLUMNS=080; run "$(fx "$NORMAL")"
eq "$RC/$ERR/${R2%% *}" "0//my-app"
t widths_never_overflow; bad=
J1=$(fx "$ALERT"' | .model.display_name="Opus 4.6 (1M context)" | .workspace.git_worktree="auth-fix"') J2=$(fx "$ALERT"' | del(.rate_limits.five_hour)')
for c in {24..130..3}; do export COLUMNS=$c; for j in "$J1" "$J2"; do run "$j"
    ((${#R1} <= c - 4)) || bad+="r1@$c "; ((c < 30 || ${#R2} <= c - 4)) || bad+="r2@$c "; done; done
eq "$bad" ""

t odd_folder_names; got=
for n in 'we\ird' $'ta\tb' $'new\nline' 'spa ce' 'ünï'; do mkrepo "$T/odd/$n" main 0
    run "$(DIR=$T/odd/$n fx "$NORMAL")"; [[ $R2 == "${n//[[:cntrl:]]/} $ICON main "* ]] && got+=ok || got+="[$R2]"; done
eq "$got" okokokokok

t detached_head; mkrepo "$T/det" main 0
git -C "$T/det" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m x; git -C "$T/det" checkout -q --detach
run "$(DIR=$T/det fx "$NORMAL")"; has "$R2" "det $ICON (detached) "

t cache_dir_symlink; mkdir "$T/victim"; ln -s "$T/victim" "$XDG_RUNTIME_DIR/claude-statusline"; run "$(fx "$NORMAL")"
eq "$RC/$(ls "$T/victim")" "0/" # never write through a planted link
t unwritable_cache; mkdir -m 500 "$XDG_RUNTIME_DIR/claude-statusline"; run "$(fx "$NORMAL")"
eq "$RC/$ERR/$([[ $R2 == *"$ICON main ●3"* ]] && echo branch)" "0//branch"
t unreadable_flag; : >"$CLAUDE_CONFIG_DIR/.ponytail-active"; chmod 000 "$CLAUDE_CONFIG_DIR/.ponytail-active"; run "$(fx "$NORMAL")"
eq "$RC/$ERR" "0/"

t two_sessions; A=$T/a B=$T/b; mkrepo "$A" main 0; mkrepo "$B" dev 0
JA=$(DIR=$A fx "$NORMAL | .session_id=\"sA\"") JB=$(DIR=$B fx "$NORMAL | .session_id=\"sB\"")
got=; for i in 1 2 3; do
    run "$JA"; [[ $R2 == "a $ICON main "* ]] && got+=A || got+=x
    run "$JB"; [[ $R2 == "b $ICON dev "* ]] && got+=B || got+=x
done
eq "$got" "ABABAB"

t killed_midrun # alternate folders so every run rescans synchronously; kill at 5–40 ms, mid-scan or after
JA=$(DIR=$A fx "$NORMAL") JD=$(fx "$NORMAL"); CF=$XDG_RUNTIME_DIR/claude-statusline/s1
declare -A SEEN=(); torn=0 i=0
for k in ${KILL_MS:-5 10 15 20 25 30 35 40 8 12 18 22 28 33}; do
    ((i++ % 2)) && J=$JA || J=$JD; printf -v d '0.%03d' "$k"
    (printf '%s' "$J" | timeout -s KILL "$d" "$SL" >/dev/null 2>&1) 2>/dev/null
    if [[ -f $CF ]]; then
        IFS=$'\x1f' read -r -d '' c1 c2 c3 c4 <"$CF"
        [[ $c1 =~ ^[0-9]+$ && -n $c4 ]] && SEEN[$c2]=1 || torn=$((torn + 1))
    fi
done
run "$JD"; IFS=$'\x1f' read -r -d '' c1 c2 c3 c4 2>/dev/null <"$CF"
eq "$RC|torn=$torn|dirs=${#SEEN[@]}|$c3|$c4" "0|torn=0|dirs=2|main|3" # dirs=2: kills landed after real writes

t git_hangs; mkdir -p "$T/shim"; printf '#!/bin/sh\nexec sleep 5\n' >"$T/shim/git"; chmod +x "$T/shim/git"
J=$(fx "$NORMAL"); s=$EPOCHREALTIME
OUT=$(printf '%s' "$J" | PATH=$T/shim:$PATH "$SL" 2>&1); RC=$?; d1=$(ms "$s")
s=$EPOCHREALTIME; printf '%s' "$J" | PATH=$T/shim:$PATH "$SL" >/dev/null 2>&1; d2=$(ms "$s")
((RC == 0 && d1 < 1500 && d2 < 50)) && pass || fail "rc=$RC first=${d1}ms second=${d2}ms"

t timeout_keeps_branch # a scan killed by timeout must not wipe the branch it already knew
R=$T/slow; mkrepo "$R" main 1; J=$(DIR=$R fx "$NORMAL"); CF=$XDG_RUNTIME_DIR/claude-statusline/s1
run "$J"; sed -i 's/^[0-9]*/0/' "$CF"           # real git primes "main ●1", then the cache looks old
PATH=$T/shim:$PATH run "$J"; sleep 2.4         # stale render; background scan hits its 2 s timeout
PATH=$T/shim:$PATH run "$J"
has "$R2" "$ICON main ●1"

t slow_status_branch # git status too slow, but the branch itself is cheap: show it on the first run
printf '#!/bin/sh\ncase "$*" in *status*) exec sleep 5;; esac\nexec %s "$@"\n' "$(command -v git)" >"$T/shim/git"
PATH=$T/shim:$PATH run "$(DIR=$T/slow fx "$NORMAL")"
has "$R2" "$ICON main"

t stale_refresh; R=$T/stale; mkrepo "$R" main 1; J=$(DIR=$R fx "$NORMAL")
run "$J"; CF=$XDG_RUNTIME_DIR/claude-statusline/s1
: >"$R/f9"; sed -i 's/^[0-9]*/0/' "$CF" # a 2nd dirty file + a cache that looks old
run "$J"; first=${R2#stale $ICON main }; sleep 0.5; run "$J"; second=${R2#stale $ICON main }
eq "${first%% *}|${second%% *}" "●1|●2" # stale render is instant, the background refresh lands next run

t perf; J=$(fx "$NORMAL"); run "$J"; s=$EPOCHREALTIME
for i in {1..20}; do printf '%s' "$J" | "$SL" >/dev/null; done
mean=$(( $(ms "$s") / 20 )); ((mean < 20)) && pass || fail "mean ${mean}ms"
[[ -n $SL_VERBOSE ]] && echo "     perf mean ${mean}ms; git_hangs first=${d1}ms second=${d2}ms"

echo "---- $FAILS failed"
exit $(( FAILS > 0 ))
