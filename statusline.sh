#!/bin/bash
# Claude Code status line. Row 1: budget (context, 5h/7d quota, cache). Row 2: location.
# Needs bash 5, jq, git and a Nerd Font. Self-check: statusline.test.sh
# Must always exit 0 with output: one failed run blanks the bar (claude-code #84384). No set -e.
export LC_ALL=C.UTF-8
shopt -s extglob
exec 2>/dev/null
NOW=$EPOCHSECONDS
command -v jq >/dev/null || { echo 'status line: install jq'; exit 0; } # otherwise: a believable but fake 0%

# \x1f-separated: unlike tab, it keeps empty fields apart and survives odd folder names.
IFS=$'\x1f' read -r -d '' SID MODEL EFFORT DIR PCT TOK ADD DEL WT U5 R5 U7 R7 US PCW PCO PTTL PCX < <(jq -j '
  def n: if type == "number" then floor else "" end;
  def s: if . == null then "" else tostring | split("\u001f") | join("") end;
  [ (.session_id|s), (.model.display_name|s), (.effort.level|s), (.workspace.current_dir|s),
    (.context_window.used_percentage|n), (.context_window.total_input_tokens|n),
    (.cost.total_lines_added|n), (.cost.total_lines_removed|n), (.workspace.git_worktree|s),
    (.rate_limits.five_hour.used_percentage|n), (.rate_limits.five_hour.resets_at|n),
    (.rate_limits.seven_day.used_percentage|n), (.rate_limits.seven_day.resets_at|n),
    (.rate_limits.spend_limit.used_percentage|n),
    (.prompt_cache.warm|s), (.prompt_cache.caching_observed|s), (.prompt_cache.ttl|s), (.prompt_cache.expires_at|n)
  ] | map(tostring) | join("\u001f")')
for v in PCT TOK ADD DEL; do [[ ${!v} =~ ^[0-9]+$ ]] || printf -v "$v" 0; done
for v in U5 R5 U7 R7 US PCX; do [[ ${!v} =~ ^[0-9]+$ ]] || printf -v "$v" ''; done
for v in MODEL EFFORT WT; do printf -v "$v" %s "${!v//[[:cntrl:]]/}"; done
[[ $COLUMNS =~ ^[1-9][0-9]*$ ]] || COLUMNS=80
MAX=$((COLUMNS - 4))

# Base 16 ANSI colors only, so terminal theme switches recolor the bar.
E=$'\e[' R=$'\e[0m'
F=${E}2m Y=${E}33m RB=${E}1\;91m G=${E}32m RD=${E}31m
SEP=" ${F}│${R} "
TRACK=${E}100m # the theme's muted color, behind the bar: no gap beside the partial block
PART=('' ▏ ▎ ▍ ▌ ▋ ▊ ▉)

lvl() { if (($1 >= $3)); then C=$RB; elif (($1 >= $2)); then C=$Y; else C=; fi; } # value warn crit
bar() { # pct -> BAR, 10 cells in eighths
    local e=$((($1 * 80 + 50) / 100)) i n
    ((e > 80)) && e=80
    BAR=
    for ((i = 0; i < e / 8; i++)); do BAR+=█; done
    n=$((e / 8))
    ((e % 8)) && { BAR+=${PART[e % 8]}; n=$((n + 1)); }
    for ((i = n; i < 10; i++)); do BAR+=' '; done
}
window() { # used resets_at W -> CD (countdown) P (pace segment) PV (pace points, empty if hidden)
    CD= P= PV=
    [[ -z $2 ]] && return
    local left=$(($2 - NOW)) el m
    ((left <= 0 || left > $3)) && return
    m=$((left / 60))
    if ((m >= 60)); then printf -v CD '%dh%02dm' $((m / 60)) $((m % 60)); elif ((m)); then CD=${m}m; else CD='<1m'; fi
    el=$((($3 - left) * 100 / $3))
    ((el < 5)) && return
    PV=$(($1 - el))
    if ((PV > 10)); then P="${RB}⇡${PV}${R}"; elif ((PV > 0)); then P="${Y}⇡${PV}${R}"; else P="⇣$((-PV))"; fi
}
vis() { local s=${1//$'\e['*([0-9;])m/}; VW=${#s}; } # visible width

# ---- row 1 pieces ----
lvl "$PCT" 60 80; CC=$C; bar "$PCT"
# Quota: Pro/Max/Ultra send 5h + 7d, a Claude apps gateway sends spend, API keys send nothing. Any one can be missing.
S5= CD5=
if [[ -n $U5 ]]; then
    lvl "$U5" 50 80; window "$U5" "$R5" 18000
    S5="${F}5h${R} ${C}${U5}%${R}${P:+ $P}"; CD5=$CD
elif [[ -n $US ]]; then
    lvl "$US" 50 80; S5="${F}spend${R} ${C}${US}%${R}"
fi
S7=
if [[ -n $U7 ]]; then
    lvl "$U7" 50 80; window "$U7" "$R7" 604800
    S7="${F}7d${R} ${C}${U7}%${R}${P:+ $P}"
    if [[ -z $S5 ]]; then S5=$S7 S7= # 5h drops out at each reset until the next reply (always, on some Ultra accounts)
    elif ((U7 < 50 && ${PV:-0} <= 10)); then S7=; fi
fi
SC=
SOON=600; [[ $PTTL == 5m ]] && SOON=120 # API keys and paid extra usage get a 5-minute cache
if [[ $PCO == true && $PCW == false ]]; then
    SC="${F}cache${R} ${Y}cold${R}"
elif [[ $PCW == true && -n $PCX ]] && ((PCX - NOW <= SOON)); then
    left=$((PCX - NOW))
    if ((left <= 0)); then SC="${F}cache${R} ${Y}cold${R}"
    elif ((left < 60)); then SC="${F}cache${R} ${Y}cold in <1m${R}"
    else SC="${F}cache${R} ${Y}cold in $((left / 60))m${R}"; fi
fi

row1() { # drop level: 1 cache, 2 7d, 3 bar, 4 tokens, 5 5h countdown
    ROW="${F}ctx${R}"
    (($1 < 3)) && ROW+=" ${CC}${TRACK}${BAR}${R}"
    ROW+=" ${CC}${PCT}%${R}"
    (($1 < 4)) && ROW+=" $((TOK / 1000))k"
    [[ -n $S5 ]] && { ROW+="$SEP$S5"; (($1 < 5)) && [[ -n $CD5 ]] && ROW+=" $CD5"; }
    (($1 < 2)) && [[ -n $S7 ]] && ROW+="$SEP$S7"
    (($1 < 1)) && [[ -n $SC ]] && ROW+="$SEP$SC"
    return 0
}
for l in 0 1 2 3 4 5; do row1 "$l"; vis "$ROW"; ((VW <= MAX)) && break; done
ROW1=$ROW

# ---- git: per-session cache "ts dir branch dirty" (\x1f-separated), refreshed off the render path ----
if [[ -n $XDG_RUNTIME_DIR ]]; then CDIR=$XDG_RUNTIME_DIR/claude-statusline; else CDIR=/tmp/claude-statusline-$UID; fi
[[ -d $CDIR ]] || mkdir -m 700 -p "$CDIR"
gitscan() { # timeout_secs -> BR DIRTY, saved via tmp + mv so a killed run never leaves the cache torn
    local l out
    out=$(timeout "$1" git -C "$DIR" --no-optional-locks status --porcelain=v2 --branch)
    if (($? == 124)); then # too slow to count files: keep the old count, the branch alone is cheap
        l=$(timeout 0.2 git -C "$DIR" branch --show-current) && BR=$l
    else
        BR= DIRTY=0
        while IFS= read -r l; do
            case $l in '# branch.head '*) BR=${l#\# branch.head } ;; '#'*) ;; ?*) DIRTY=$((DIRTY + 1)) ;; esac
        done <<<"$out"
    fi
    printf '%s\x1f%s\x1f%s\x1f%s' "$NOW" "$DIR" "$BR" "$DIRTY" >"$CF.$BASHPID" && mv -f "$CF.$BASHPID" "$CF"
}
BR= DIRTY=0
if [[ -O $CDIR && ! -L $CDIR && -n $DIR && -n $SID ]]; then # never trust a cache dir (or link) someone else created
    CF=$CDIR/${SID//[^A-Za-z0-9_-]/_}
    TS= CDR=
    [[ -f $CF ]] && IFS=$'\x1f' read -r -d '' TS CDR BR DIRTY <"$CF"
    [[ $DIRTY =~ ^[0-9]+$ ]] || DIRTY=0
    if [[ $CDR != "$DIR" ]]; then # no cache yet, or /cd moved the session: scan now, briefly
        BR= DIRTY=0; gitscan 1
    elif TS=${TS//[^0-9]/}; ((NOW - ${TS:-0} > 5)); then
        (exec 9>"$CF.lock" && flock -n 9 && gitscan 2) </dev/null >/dev/null &
    fi
fi

# ---- row 2 pieces ----
FOLD=${DIR##*/}; [[ $DIR == / ]] && FOLD=/; FOLD=${FOLD//[[:cntrl:]]/}
SBR=
[[ -n $BR ]] && { SBR=$'\uf418'" ${BR//[[:cntrl:]]/}"; ((DIRTY)) && SBR+=" ${Y}●${DIRTY}${R}"; }
SLN=
((ADD || DEL)) && SLN="${G}+${ADD}${R} ${RD}-${DEL}${R}"
SWT=
[[ -n $WT ]] && SWT="${F}wt:${R}${WT}"
SPT= PTF=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.ponytail-active
if [[ -f $PTF ]]; then
    mode=; read -r mode <"$PTF"; mode=${mode//[^[:alnum:]_-]/}
    if [[ -z $mode || $mode == full ]]; then SPT="${G}[PONYTAIL]${R}"
    elif [[ $mode == ultra ]]; then SPT="${Y}[PONYTAIL:ULTRA]${R}"
    else SPT="${G}[PONYTAIL:${mode^^}]${R}"; fi
fi

row2() { # drop level: 1 ponytail, 2 ±lines, 3 effort, 4 model, 5 worktree, 6 folder; the branch stays (or the folder, outside git)
    local m=
    ROW=
    { (($1 < 6)) || [[ -z $SBR ]]; } && ROW=$FOLD
    [[ -n $SBR ]] && ROW+="${ROW:+ }$SBR"
    (($1 < 2)) && [[ -n $SLN ]] && ROW+="${ROW:+ }$SLN"
    (($1 < 5)) && [[ -n $SWT ]] && ROW+="${ROW:+$SEP}$SWT"
    (($1 < 4)) && m=$MODEL
    (($1 < 3)) && [[ -n $EFFORT ]] && m+="${m:+ }${F}${EFFORT}${R}"
    [[ -n $m ]] && ROW+="${ROW:+$SEP}$m"
    (($1 < 1)) && [[ -n $SPT ]] && ROW+="${ROW:+$SEP}$SPT"
    return 0
}
for l in 0 1 2 3 4 5 6; do row2 "$l"; vis "$ROW"; ((VW <= MAX)) && break; done
ROW2=$ROW

printf '%s\n%s\n' "$ROW1" "$ROW2"
exit 0
