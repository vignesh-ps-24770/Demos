#!/bin/bash
# JVM Memory Breakdown Analyzer
# Usage: ./script.sh <PID>

set -euo pipefail

# ─── helpers ────────────────────────────────────────────────────────────────

die() { echo "ERROR: $*" >&2; exit 1; }

mb() {
  # Convert KB to MB with 2 decimal places using bc
  local kb="$1"
  printf "%.2f" "$(echo "scale=2; $kb / 1024" | bc)"
}

pct() {
  # Compute percentage: pct <value> <total>
  local val="$1" tot="$2"
  if [ "$tot" -eq 0 ]; then echo "0.00"; return; fi
  printf "%.2f" "$(echo "scale=2; $val * 100 / $tot" | bc)"
}

box_line() {
  # Print a section header box line
  local title="$1"
  echo ""
  echo "╔══════════════════════════════════════════════════════════════════════════════╗"
  printf "║  %-74s║\n" "$title"
  echo "╚══════════════════════════════════════════════════════════════════════════════╝"
}

# ─── argument check ─────────────────────────────────────────────────────────

[ $# -ge 1 ] || die "Usage: $0 <PID>"
PID="$1"

# Validate PID is numeric
[[ "$PID" =~ ^[0-9]+$ ]] || die "PID must be a number, got: $PID"

# Check process exists
[ -d "/proc/$PID" ] || die "No process with PID $PID"

# Check we can read smaps
[ -r "/proc/$PID/smaps" ] || die "Cannot read /proc/$PID/smaps (run as root or same user as the process)"

# ─── Section 1: Process Overview ─────────────────────────────────────────────

box_line "SECTION 1 — PROCESS OVERVIEW"

TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
CPU_CORES=$(nproc 2>/dev/null || echo "?")

# Count threads from /proc/PID/status
THREADS=$(grep -m1 '^Threads:' /proc/$PID/status 2>/dev/null | awk '{print $2}' || echo 0)

# Count connections for this PID
CONNECTIONS=$(ss -tnp 2>/dev/null | grep -c "pid=$PID," || true)
CONNECTIONS=${CONNECTIONS:-0}

# Cmdline / process name
PROCESS_NAME=$(cat /proc/$PID/cmdline 2>/dev/null | tr '\0' ' ' | cut -c1-80 || echo "unknown")

printf "  PID            : %s\n" "$PID"
printf "  Date/Time      : %s\n" "$TIMESTAMP"
printf "  CPU Cores      : %s\n" "$CPU_CORES"
printf "  Threads        : %s\n" "$THREADS"
printf "  Connections    : %s\n" "$CONNECTIONS"
printf "  Process        : %s\n" "$PROCESS_NAME"

# ─── Library Detection ───────────────────────────────────────────────────────

echo ""
echo "  Detected Libraries:"

# Search classpath jars via /proc/PID/maps
MAPS_LIBS=$(cat /proc/$PID/maps 2>/dev/null || true)

detect_lib() {
  local name="$1" pattern="$2"
  if echo "$MAPS_LIBS" | grep -qi "$pattern" 2>/dev/null; then
    printf "    ✓ %s\n" "$name"
    echo "$name"
  fi
}

HAS_TOMCAT=$(    echo "$MAPS_LIBS" | grep -qi 'tomcat\|catalina'    && echo 1 || echo 0)
HAS_NETTY=$(     echo "$MAPS_LIBS" | grep -qi 'netty'               && echo 1 || echo 0)
HAS_REDIS=$(     echo "$MAPS_LIBS" | grep -qi 'jedis\|lettuce\|redisson' && echo 1 || echo 0)
HAS_OKHTTP=$(    echo "$MAPS_LIBS" | grep -qi 'okhttp'              && echo 1 || echo 0)
HAS_KAFKA=$(     echo "$MAPS_LIBS" | grep -qi 'kafka'               && echo 1 || echo 0)
HAS_SSL=$(       echo "$MAPS_LIBS" | grep -qi 'ssl\|conscrypt'      && echo 1 || echo 0)
HAS_GRPC=$(      echo "$MAPS_LIBS" | grep -qi 'grpc'                && echo 1 || echo 0)
HAS_RABBIT=$(    echo "$MAPS_LIBS" | grep -qi 'rabbit\|amqp'        && echo 1 || echo 0)
HAS_MONGO=$(     echo "$MAPS_LIBS" | grep -qi 'mongo'               && echo 1 || echo 0)
HAS_ELASTIC=$(   echo "$MAPS_LIBS" | grep -qi 'elastic\|lucene'     && echo 1 || echo 0)
HAS_HTTPCLIENT=$(echo "$MAPS_LIBS" | grep -qi 'httpclient\|apache-http' && echo 1 || echo 0)
HAS_TARANTOOL=$( echo "$MAPS_LIBS" | grep -qi 'tarantool'           && echo 1 || echo 0)
HAS_NIOCLIENT=$( echo "$MAPS_LIBS" | grep -qi 'nioclient\|asynchttpclient' && echo 1 || echo 0)

[ "$HAS_TOMCAT"     = "1" ] && printf "    ✓ Tomcat\n"
[ "$HAS_NETTY"      = "1" ] && printf "    ✓ Netty\n"
[ "$HAS_REDIS"      = "1" ] && printf "    ✓ Redis (Jedis/Lettuce/Redisson)\n"
[ "$HAS_OKHTTP"     = "1" ] && printf "    ✓ OkHttp\n"
[ "$HAS_KAFKA"      = "1" ] && printf "    ✓ Kafka\n"
[ "$HAS_SSL"        = "1" ] && printf "    ✓ SSL/TLS\n"
[ "$HAS_GRPC"       = "1" ] && printf "    ✓ gRPC\n"
[ "$HAS_RABBIT"     = "1" ] && printf "    ✓ RabbitMQ\n"
[ "$HAS_MONGO"      = "1" ] && printf "    ✓ MongoDB\n"
[ "$HAS_ELASTIC"    = "1" ] && printf "    ✓ Elasticsearch\n"
[ "$HAS_HTTPCLIENT" = "1" ] && printf "    ✓ HttpClient (Apache)\n"
[ "$HAS_TARANTOOL"  = "1" ] && printf "    ✓ Tarantool\n"
[ "$HAS_NIOCLIENT"  = "1" ] && printf "    ✓ NIOClient\n"

DETECTED_COUNT=$(( HAS_TOMCAT + HAS_NETTY + HAS_REDIS + HAS_OKHTTP + HAS_KAFKA + \
                   HAS_SSL + HAS_GRPC + HAS_RABBIT + HAS_MONGO + HAS_ELASTIC + \
                   HAS_HTTPCLIENT + HAS_TARANTOOL + HAS_NIOCLIENT ))
[ "$DETECTED_COUNT" -eq 0 ] && echo "    (none detected)"

# ─── Section 2: Process Memory ────────────────────────────────────────────────

box_line "SECTION 2 — PROCESS MEMORY"

STATUS_FILE="/proc/$PID/status"
VM_RSS=$(  grep -m1 '^VmRSS:'  "$STATUS_FILE" 2>/dev/null | awk '{print $2}' || echo 0)
VM_SWAP=$( grep -m1 '^VmSwap:' "$STATUS_FILE" 2>/dev/null | awk '{print $2}' || echo 0)
VM_RSS=${VM_RSS:-0}
VM_SWAP=${VM_SWAP:-0}
VM_EFFECTIVE=$(( VM_RSS + VM_SWAP ))

printf "  %-20s : %s MB\n" "VmRSS"     "$(mb $VM_RSS)"
printf "  %-20s : %s MB\n" "VmSwap"    "$(mb $VM_SWAP)"
printf "  %-20s : %s MB\n" "Effective (RSS+Swap)" "$(mb $VM_EFFECTIVE)"

SWAP_MB=$(echo "scale=0; $VM_SWAP / 1024" | bc)
if [ "$VM_SWAP" -gt $((100 * 1024)) ]; then
  echo ""
  echo "  ⚠  WARNING: Process is swapping! ${SWAP_MB} MB on swap."
fi

# ─── Section 3: JVM Memory Regions ───────────────────────────────────────────

box_line "SECTION 3 — JVM MEMORY REGIONS"

# Run jcmd commands (may fail if not Java or no permissions)
HEAP_INFO=$(jcmd "$PID" GC.heap_info 2>/dev/null || true)
HEAP_USED_KB=0
HEAP_COMMITTED_KB=0
HEAP_MAX_KB=0
HEAP_START_ADDR=""
HEAP_END_ADDR=""

# Parse G1GC heap info
# Example line: "garbage-first heap   total 8388608K, used 4000000K [0x00000006c0000000, 0x0000000800000000)"
if echo "$HEAP_INFO" | grep -q 'heap'; then
  HEAP_USED_KB=$(echo "$HEAP_INFO" | grep -oP 'used \K[0-9]+(?=K)' | head -1 || echo 0)
  HEAP_COMMITTED_KB=$(echo "$HEAP_INFO" | grep -oP 'total \K[0-9]+(?=K)' | head -1 || echo 0)
  # Max from Xmx: try to get from heap_info line with "reserved"
  HEAP_MAX_KB=$(echo "$HEAP_INFO" | grep -oP 'reserved \K[0-9]+(?=K)' | head -1 || echo 0)
  [ -z "$HEAP_MAX_KB" ] && HEAP_MAX_KB=0
  [ -z "$HEAP_USED_KB" ] && HEAP_USED_KB=0
  [ -z "$HEAP_COMMITTED_KB" ] && HEAP_COMMITTED_KB=0

  # Extract heap address range [start, end)
  HEAP_ADDR_LINE=$(echo "$HEAP_INFO" | grep -oP '\[0x[0-9a-f]+, 0x[0-9a-f]+\)' | head -1 || true)
  if [ -n "$HEAP_ADDR_LINE" ]; then
    HEAP_START_ADDR=$(echo "$HEAP_ADDR_LINE" | grep -oP '(?<=\[)0x[0-9a-f]+' | head -1 || true)
    HEAP_END_ADDR=$(echo "$HEAP_ADDR_LINE" | grep -oP '0x[0-9a-f]+(?=\))' | tail -1 || true)
  fi

  # Young / Survivor / Old region counts
  YOUNG_REGIONS=$(echo "$HEAP_INFO" | grep -oP 'Eden regions:\K\s*[0-9]+' | tr -d ' ' | head -1 || echo 0)
  SURV_REGIONS=$(echo  "$HEAP_INFO" | grep -oP 'Survivor regions:\K\s*[0-9]+' | tr -d ' ' | head -1 || echo 0)
  OLD_REGIONS=$(echo   "$HEAP_INFO" | grep -oP 'Old regions:\K\s*[0-9]+' | tr -d ' ' | head -1 || echo 0)
  REGION_SIZE_MB=$(echo "$HEAP_INFO" | grep -oP 'region size \K[0-9]+(?=M)' | head -1 || echo 1)

  [ -z "$YOUNG_REGIONS" ] && YOUNG_REGIONS=0
  [ -z "$SURV_REGIONS"  ] && SURV_REGIONS=0
  [ -z "$OLD_REGIONS"   ] && OLD_REGIONS=0
  [ -z "$REGION_SIZE_MB" ] && REGION_SIZE_MB=1

  # Metaspace
  META_INFO=$(jcmd "$PID" VM.native_memory summary 2>/dev/null | grep -A5 'Class' || true)
  # fallback: parse from GC.heap_info output for metaspace
  META_USED_KB=$(echo "$HEAP_INFO"  | grep -i 'metaspace' | grep -oP 'used \K[0-9]+(?=K)' | head -1 || echo 0)
  META_COMMITTED_KB=$(echo "$HEAP_INFO" | grep -i 'metaspace' | grep -oP 'committed \K[0-9]+(?=K)' | head -1 || echo 0)
  META_RESERVED_KB=$(echo "$HEAP_INFO"  | grep -i 'metaspace' | grep -oP 'reserved \K[0-9]+(?=K)' | head -1 || echo 0)
  CLASS_USED_KB=$(echo "$HEAP_INFO"     | grep -i 'class space' | grep -oP 'used \K[0-9]+(?=K)' | head -1 || echo 0)

  [ -z "$META_USED_KB" ]      && META_USED_KB=0
  [ -z "$META_COMMITTED_KB" ] && META_COMMITTED_KB=0
  [ -z "$META_RESERVED_KB" ]  && META_RESERVED_KB=0
  [ -z "$CLASS_USED_KB" ]     && CLASS_USED_KB=0

  HEAP_PCT=0
  [ "$HEAP_MAX_KB" -gt 0 ] && HEAP_PCT=$(pct "$HEAP_USED_KB" "$HEAP_MAX_KB")

  echo ""
  echo "  ── Heap ───────────────────────────────────────────────────────────────────"
  printf "  %-20s : %s MB\n" "Used"      "$(mb $HEAP_USED_KB)"
  printf "  %-20s : %s MB\n" "Committed" "$(mb $HEAP_COMMITTED_KB)"
  [ "$HEAP_MAX_KB" -gt 0 ] && printf "  %-20s : %s MB\n" "Max (Reserved)" "$(mb $HEAP_MAX_KB)"
  printf "  %-20s : %s%%\n" "Usage" "$HEAP_PCT"

  PCT_INT=$(echo "$HEAP_PCT" | cut -d. -f1)
  { [ "${PCT_INT:-0}" -ge 85 ] && echo "  ⚠  WARNING: Heap usage > 85%!"; } || true
  [ -n "$HEAP_START_ADDR" ] && printf "  %-20s : %s – %s\n" "Address Range" "$HEAP_START_ADDR" "$HEAP_END_ADDR"

  echo ""
  echo "  ── Metaspace ──────────────────────────────────────────────────────────────"
  printf "  %-20s : %s MB\n" "Used"      "$(mb $META_USED_KB)"
  printf "  %-20s : %s MB\n" "Committed" "$(mb $META_COMMITTED_KB)"
  printf "  %-20s : %s MB\n" "Reserved"  "$(mb $META_RESERVED_KB)"
  printf "  %-20s : %s MB\n" "Class Space Used" "$(mb $CLASS_USED_KB)"

  echo ""
  echo "  ── G1GC Regions (region size: ${REGION_SIZE_MB} MB each) ─────────────────────────────"
  YOUNG_MB=$(( YOUNG_REGIONS * REGION_SIZE_MB ))
  SURV_MB=$(( SURV_REGIONS * REGION_SIZE_MB ))
  OLD_MB=$(( OLD_REGIONS * REGION_SIZE_MB ))
  printf "  %-20s : %s regions (%s MB)\n" "Eden (Young)"   "$YOUNG_REGIONS" "$YOUNG_MB"
  printf "  %-20s : %s regions (%s MB)\n" "Survivors"      "$SURV_REGIONS"  "$SURV_MB"
  printf "  %-20s : %s regions (%s MB)\n" "Old"            "$OLD_REGIONS"   "$OLD_MB"
else
  echo "  (jcmd GC.heap_info not available — not a Java process or insufficient permissions)"
  HEAP_MAX_KB=0
fi

# ─── Section 4: Full Memory Accounting ────────────────────────────────────────

box_line "SECTION 4 — FULL MEMORY ACCOUNTING (from /proc/$PID/smaps)"
echo ""
echo "  Categorizing all VMAs..."
echo ""

# Convert heap addresses to decimal for range comparisons in awk
# awk will do hex comparison using strtonum — but we must use mawk-compatible approach
# We pass the heap start/end as hex strings and compare using sprintf

SMAPS_FILE="/proc/$PID/smaps"

# Compute expected sizes for GC structures (in KB) from heap reserved size
# Card Table  ≈ heap_reserved / 512
# Mark Bitmap ≈ heap_reserved / 64
# BOT         ≈ heap_reserved / 512
CARD_TABLE_KB=0
BITMAP_KB=0
BOT_KB=0
if [ "$HEAP_MAX_KB" -gt 0 ]; then
  CARD_TABLE_KB=$(echo "scale=0; $HEAP_MAX_KB / 512" | bc)
  BITMAP_KB=$(echo "scale=0; $HEAP_MAX_KB / 64" | bc)
  BOT_KB=$(echo "scale=0; $HEAP_MAX_KB / 512" | bc)
fi

# Use awk to parse smaps and categorize
# We pass heap start/end as hex strings; awk will compare using hex arithmetic via sprintf
SMAPS_DATA=$(awk -v heap_start="$HEAP_START_ADDR" \
                 -v heap_end="$HEAP_END_ADDR" \
                 -v card_kb="$CARD_TABLE_KB" \
                 -v bitmap_kb="$BITMAP_KB" \
                 -v bot_kb="$BOT_KB" \
'
# Helper: convert hex string (with or without 0x) to decimal via standard awk
function hex2dec(h,   s, n, i, c, val) {
  s = tolower(h)
  sub(/^0x/, "", s)
  n = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c >= "0" && c <= "9") val = c + 0
    else if (c == "a") val = 10
    else if (c == "b") val = 11
    else if (c == "c") val = 12
    else if (c == "d") val = 13
    else if (c == "e") val = 14
    else if (c == "f") val = 15
    else val = 0
    n = n * 16 + val
  }
  return n
}

function within20pct(sz, target,   lo, hi) {
  if (target <= 0) return 0
  lo = target * 0.80
  hi = target * 1.20
  return (sz >= lo && sz <= hi)
}

BEGIN {
  hs = (heap_start != "") ? hex2dec(heap_start) : 0
  he = (heap_end   != "") ? hex2dec(heap_end)   : 0

  # Named constants for VMA size thresholds (in KB)
  METASPACE_MIN_KB    = 1048000   # ~1 GB metaspace reservation lower bound
  METASPACE_MAX_KB    = 1050000   # ~1 GB metaspace reservation upper bound
  THREAD_STACK_MIN_KB = 1000      # thread stack lower bound (~1 MB)
  THREAD_STACK_MAX_KB = 1025      # thread stack upper bound (~1 MB)
  ARENA_MIN_KB        = 16384     # glibc malloc arena lower bound (16 MB)
  ARENA_MAX_KB        = 65536     # glibc malloc arena upper bound (64 MB)
  SMALL_NATIVE_MAX_KB = 1024      # small native upper bound
  MEDIUM_NATIVE_MAX_KB= 16384     # medium native upper bound

  # category counters: _n=count, _r=rss(KB), _s=swap(KB)
  # Categories: heap, meta, tstack, codecache, card, bitmap, bot, arena, smallnat, mednat, solib, jar, cheap, other

  card_matched  = 0
  bitmap_matched= 0
  bot_matched   = 0
  prev_was_guard= 0
}

/^[0-9a-f]+-[0-9a-f]+ / {
  # New VMA header line: addr-addr perm offset dev inode [path...]
  # Use lowercase-only hex to avoid matching smaps metric lines like "Anonymous:"
  split($1, ab, "-")
  vma_start = hex2dec(ab[1])
  vma_end   = hex2dec(ab[2])
  perm      = $2

  # Reconstruct path (field 6 onwards)
  path = ""
  for (i = 6; i <= NF; i++) {
    path = (i == 6) ? $i : path " " $i
  }
  path = (NF >= 6) ? path : ""

  # Reset per-VMA accumulators
  cur_size = 0
  cur_rss  = 0
  cur_swap = 0

  next
}

/^Size:/    { cur_size = $2 }
/^Rss:/     { cur_rss  = $2 }

/^Swap:/ {
  cur_swap = $2

  is_anon = (path == "" || path ~ /^\[anon/)
  is_exec = (perm ~ /x/)
  is_rw   = (perm ~ /rw/)
  is_guard= (perm ~ /---/)

  # ── Categorize ──────────────────────────────────────────────────────

  cat = "other"

  if (path ~ /\[heap\]/) {
    cat = "cheap"

  } else if (path != "" && path !~ /^\[/ && path ~ /\.so/) {
    cat = "solib"

  } else if (path != "" && path !~ /^\[/ && path ~ /\.jar/) {
    cat = "jar"

  } else if (path != "" && path !~ /^\[/) {
    cat = "other"

  } else if (is_exec) {
    # CodeCache / JIT: anonymous VMAs with execute bit
    cat = "codecache"

  } else if (is_guard) {
    prev_was_guard = 1
    cat = "other"
    # (guard pages themselves go to other, but flag for stack detection)
    heap_n["other"]++
    heap_r["other"] += cur_rss
    heap_s["other"] += cur_swap
    next

  } else if (is_anon && is_rw) {
    # Java Heap: VMA within heap address range
    if (hs > 0 && he > 0 && vma_start >= hs && vma_end <= he) {
      cat = "heap"

    # Metaspace: anonymous rw VMA ~1 GB size
    } else if (cur_size >= METASPACE_MIN_KB && cur_size <= METASPACE_MAX_KB) {
      cat = "meta"

    # Thread stack: anonymous rw VMA exactly ~1 MB, preceded by guard
    } else if (prev_was_guard && cur_size >= THREAD_STACK_MIN_KB && cur_size <= THREAD_STACK_MAX_KB) {
      cat = "tstack"

    # CodeCache / JIT — already handled above by is_exec, but rwx also counts
    # (already caught by is_exec above)

    # GC Card Table: ~heap_reserved/512 within 20%
    } else if (card_kb > 0 && card_matched == 0 && within20pct(cur_size, card_kb)) {
      cat = "card"
      card_matched = 1

    # GC Mark Bitmaps: ~heap_reserved/64 within 20%, up to 2 matches
    } else if (bitmap_kb > 0 && bitmap_matched < 2 && within20pct(cur_size, bitmap_kb)) {
      cat = "bitmap"
      bitmap_matched++

    # GC BOT: ~heap_reserved/512 within 20%, after card table
    } else if (bot_kb > 0 && bot_matched == 0 && card_matched == 1 && within20pct(cur_size, bot_kb)) {
      cat = "bot"
      bot_matched = 1

    # glibc malloc arenas: anonymous rw, 16 MB – 64 MB
    } else if (cur_size >= ARENA_MIN_KB && cur_size <= ARENA_MAX_KB) {
      cat = "arena"

    # Small native: < 1024 KB
    } else if (cur_size < SMALL_NATIVE_MAX_KB) {
      cat = "smallnat"

    # Medium native: 1024 – 16384 KB
    } else if (cur_size >= SMALL_NATIVE_MAX_KB && cur_size < MEDIUM_NATIVE_MAX_KB) {
      cat = "mednat"

    } else {
      cat = "other"
    }
  } else {
    cat = "other"
  }

  heap_n[cat]++
  heap_r[cat] += cur_rss
  heap_s[cat] += cur_swap

  # Reset guard flag unless this was a guard
  prev_was_guard = is_guard
}

END {
  # Print results: category, count, rss_kb, swap_kb
  cats = "heap meta tstack codecache card bitmap bot arena smallnat mednat solib jar cheap other"
  n = split(cats, ca, " ")
  for (i = 1; i <= n; i++) {
    c = ca[i]
    printf "%s\t%d\t%d\t%d\n", c, heap_n[c]+0, heap_r[c]+0, heap_s[c]+0
  }
}
' "$SMAPS_FILE")

# Parse results into variables
declare -A CAT_N CAT_R CAT_S
CAT_NAMES=("heap" "meta" "tstack" "codecache" "card" "bitmap" "bot" "arena" "smallnat" "mednat" "solib" "jar" "cheap" "other")
CAT_LABELS=(
  "Java Heap"
  "Metaspace"
  "Thread Stacks"
  "CodeCache / JIT"
  "GC Card Table"
  "GC Mark Bitmaps"
  "GC BOT"
  "glibc Malloc Arenas"
  "Small Native (<1MB)"
  "Medium Native (1-16MB)"
  "Shared Libraries (.so)"
  "JAR files"
  "C Heap [heap]"
  "Other"
)

TOTAL_RSS_KB=0
TOTAL_SWAP_KB=0

while IFS=$'\t' read -r cat n r s; do
  CAT_N[$cat]=$n
  CAT_R[$cat]=$r
  CAT_S[$cat]=$s
done <<< "$SMAPS_DATA"

printf "  %-28s %8s %10s %10s %10s\n" "Category" "Count" "RSS(MB)" "Swap(MB)" "Total(MB)"
printf "  %-28s %8s %10s %10s %10s\n" "────────────────────────────" "────────" "──────────" "──────────" "──────────"

for i in "${!CAT_NAMES[@]}"; do
  cat="${CAT_NAMES[$i]}"
  label="${CAT_LABELS[$i]}"
  n="${CAT_N[$cat]:-0}"
  r="${CAT_R[$cat]:-0}"
  s="${CAT_S[$cat]:-0}"
  t=$(( r + s ))
  TOTAL_RSS_KB=$(( TOTAL_RSS_KB + r ))
  TOTAL_SWAP_KB=$(( TOTAL_SWAP_KB + s ))
  printf "  %-28s %8d %10s %10s %10s\n" \
    "$label" "$n" "$(mb $r)" "$(mb $s)" "$(mb $t)"
done

TOTAL_KB=$(( TOTAL_RSS_KB + TOTAL_SWAP_KB ))
printf "  %-28s %8s %10s %10s %10s\n" "────────────────────────────" "────────" "──────────" "──────────" "──────────"
printf "  %-28s %8s %10s %10s %10s\n" "TOTAL" "" "$(mb $TOTAL_RSS_KB)" "$(mb $TOTAL_SWAP_KB)" "$(mb $TOTAL_KB)"

echo ""
DELTA_RSS=$(( TOTAL_RSS_KB - VM_RSS ))
DELTA_SWAP=$(( TOTAL_SWAP_KB - VM_SWAP ))
DELTA_TOTAL=$(( DELTA_RSS + DELTA_SWAP ))
printf "  Validation vs /proc/status:  RSS delta = %s MB,  Swap delta = %s MB,  Total delta = %s MB\n" \
  "$(mb $DELTA_RSS)" "$(mb $DELTA_SWAP)" "$(mb $DELTA_TOTAL)"

# Store arena stats for later use
ARENA_N="${CAT_N[arena]:-0}"
ARENA_RSS="${CAT_R[arena]:-0}"
ARENA_SWAP="${CAT_S[arena]:-0}"
ARENA_TOTAL_KB=$(( ARENA_RSS + ARENA_SWAP ))
ARENA_TOTAL_MB=$(echo "scale=0; $ARENA_TOTAL_KB / 1024" | bc)

# ─── Section 5: Connection Analysis ──────────────────────────────────────────

box_line "SECTION 5 — CONNECTION ANALYSIS"
echo ""

SS_ALL=$(ss -tnp 2>/dev/null || true)
SS_LISTEN=$(ss -tlnp 2>/dev/null || true)

# Total connections for this PID
CONN_TOTAL=$({ echo "$SS_ALL" | grep -c "pid=$PID," || true; })
CONN_TOTAL=${CONN_TOTAL:-0}
printf "  Total connections for PID %s: %s\n" "$PID" "$CONN_TOTAL"

echo ""
echo "  Top 5 listening ports (by connection count):"
{ echo "$SS_LISTEN" | grep "pid=$PID," || true; } | awk '{
  # Extract local port from field 4 (addr:port)
  n = split($4, a, ":")
  port = a[n]
  cnt[port]++
}
END {
  for (p in cnt) printf "    port %-6s : %d connections\n", p, cnt[p]
}' | sort -t: -k2 -rn | head -5

echo ""
echo "  Top 10 inbound connections by local port:"
{ echo "$SS_ALL" | grep "pid=$PID," || true; } | awk '{
  n = split($4, a, ":")
  port = a[n]
  cnt[port]++
}
END {
  for (p in cnt) printf "    local port %-6s : %d\n", p, cnt[p]
}' | sort -t: -k2 -rn | head -10

echo ""
echo "  Connection states:"
{ echo "$SS_ALL" | grep "pid=$PID," || true; } | awk '{
  state[$1]++
}
END {
  for (s in state) printf "    %-15s : %d\n", s, state[s]
}' | sort -k3 -rn

# ─── Section 6: Key Observations & Warnings ──────────────────────────────────

box_line "SECTION 6 — KEY OBSERVATIONS & WARNINGS"
echo ""

HAS_ISSUES=0
WARNINGS=""
RECOMMENDATIONS=""

# Swap warnings
SWAP_MB_INT=$(echo "scale=0; $VM_SWAP / 1024" | bc)
if [ "$VM_SWAP" -gt $((500 * 1024)) ]; then
  WARNINGS="${WARNINGS}  ❌ CRITICAL: Heavy swapping — ${SWAP_MB_INT} MB on swap, performance severely degraded\n"
  RECOMMENDATIONS="${RECOMMENDATIONS}  • Consider adding RAM or reducing maxConnections\n"
  HAS_ISSUES=1
elif [ "$VM_SWAP" -gt $((100 * 1024)) ]; then
  WARNINGS="${WARNINGS}  ⚠  WARNING: Moderate swapping — ${SWAP_MB_INT} MB on swap\n"
  HAS_ISSUES=1
fi

# glibc arena warnings
if [ "$ARENA_TOTAL_KB" -gt $((500 * 1024)) ]; then
  WARNINGS="${WARNINGS}  ⚠  WARNING: glibc malloc arena fragmentation — ${ARENA_TOTAL_MB} MB in ${ARENA_N} arenas. Fix: export MALLOC_ARENA_MAX=4\n"
  RECOMMENDATIONS="${RECOMMENDATIONS}  • export MALLOC_ARENA_MAX=4\n"
  HAS_ISSUES=1
elif [ "$ARENA_TOTAL_KB" -gt $((200 * 1024)) ]; then
  WARNINGS="${WARNINGS}  ℹ  INFO: glibc malloc arenas using ${ARENA_TOTAL_MB} MB in ${ARENA_N} arenas\n"
fi

# Heap pressure
if [ "$HEAP_MAX_KB" -gt 0 ]; then
  PCT_INT=$(echo "scale=0; $HEAP_USED_KB * 100 / $HEAP_MAX_KB" | bc)
  PCT_INT=${PCT_INT:-0}
  if [ "$PCT_INT" -ge 85 ]; then
    WARNINGS="${WARNINGS}  ⚠  WARNING: Heap pressure — ${PCT_INT}% used\n"
    HAS_ISSUES=1
  elif [ "$PCT_INT" -ge 70 ]; then
    WARNINGS="${WARNINGS}  ℹ  INFO: Heap usage elevated at ${PCT_INT}%\n"
  fi
fi

# Connection count warnings
if [ "$CONN_TOTAL" -gt 1000 ]; then
  WARNINGS="${WARNINGS}  ⚠  WARNING: High connection count — ${CONN_TOTAL} connections\n"
  HAS_ISSUES=1
elif [ "$CONN_TOTAL" -gt 500 ]; then
  WARNINGS="${WARNINGS}  ℹ  INFO: Elevated connection count — ${CONN_TOTAL} connections\n"
fi

# Thread count warnings
if [ "$THREADS" -gt 1000 ]; then
  WARNINGS="${WARNINGS}  ⚠  WARNING: High thread count — ${THREADS} threads\n"
  HAS_ISSUES=1
fi

if [ -n "$WARNINGS" ]; then
  printf "%b" "$WARNINGS"
else
  echo "  ✓ No significant issues detected."
fi

# Recommended flags (only if issues)
if [ "$HAS_ISSUES" -eq 1 ] && [ -n "$RECOMMENDATIONS" ]; then
  echo ""
  echo "  Recommended Actions:"
  printf "%b" "$RECOMMENDATIONS"
fi

# ─── Section 7: Class Histogram ───────────────────────────────────────────────

box_line "SECTION 7 — CLASS HISTOGRAM (Top 20 by Shallow Bytes)"
echo ""

HISTOGRAM=$(jcmd "$PID" GC.class_histogram 2>/dev/null || true)

if [ -n "$HISTOGRAM" ]; then
  # Parse histogram: columns are: num, instances, bytes, class-name
  # Skip header lines, take top 20 data lines
  echo "$HISTOGRAM" | awk '
  NR <= 3 { next }   # skip header
  /^Total/ { total_inst=$2; total_bytes=$3; totline=1; next }
  /^[[:space:]]*[0-9]+:/ {
    rank=$1; gsub(/:/, "", rank)
    inst=$2; bytes=$3; cls=$4
    if (rank+0 <= 20) {
      printf "  %4d  %12d  %10.2f MB  %s\n", rank+0, inst+0, bytes/1024/1024, cls
    }
  }
  END {
    if (totline) {
      printf "  %4s  %12d  %10.2f MB  %s\n", "----", total_inst+0, total_bytes/1024/1024, "(TOTAL)"
    }
  }
'
else
  echo "  (jcmd GC.class_histogram not available)"
fi

# ─── Section 8: Library Object Counts ─────────────────────────────────────────

box_line "SECTION 8 — LIBRARY OBJECT COUNTS (informational — use MAT/heap dump for actual memory attribution)"
echo ""

if [ -z "$HISTOGRAM" ]; then
  echo "  (jcmd GC.class_histogram not available — cannot show object counts)"
else
  # Helper function to count instances of a pattern in the histogram
  count_class() {
    local pattern="$1"
    { echo "$HISTOGRAM" | grep -iP "$pattern" || true; } | awk '{sum+=$2} END{print sum+0}'
  }

  # ── Netty ──────────────────────────────────────────────────────────────────
  if [ "$HAS_NETTY" = "1" ]; then
    echo "  ── Netty ────────────────────────────────────────────────────────────────────"
    NETTY_DIRECT_ARENAS=$(count_class 'PoolArena\$DirectArena|PoolArena\.DirectArena')
    NETTY_HEAP_ARENAS=$(count_class   'PoolArena\$HeapArena|PoolArena\.HeapArena')
    NETTY_POOL_CHUNK=$(count_class    'PoolChunk\b')
    NETTY_SUBPAGE=$(count_class       'PoolSubpage\b')
    NETTY_EVENT_LOOP=$(count_class    'NioEventLoop\b')
    NETTY_HANDLE=$(count_class        'Recycler\$DefaultHandle|Recycler\.DefaultHandle')
    NETTY_CACHE_ENTRY=$(count_class   'MemoryRegionCache\$Entry|MemoryRegionCache\.Entry')
    printf "  %-40s : %d\n" "PoolArena DirectArena"         "$NETTY_DIRECT_ARENAS"
    printf "  %-40s : %d\n" "PoolArena HeapArena"           "$NETTY_HEAP_ARENAS"
    printf "  %-40s : %d\n" "PoolChunk"                     "$NETTY_POOL_CHUNK"
    printf "  %-40s : %d\n" "PoolSubpage"                   "$NETTY_SUBPAGE"
    printf "  %-40s : %d\n" "NioEventLoop"                  "$NETTY_EVENT_LOOP"
    printf "  %-40s : %d\n" "Recycler\$DefaultHandle"       "$NETTY_HANDLE"
    printf "  %-40s : %d\n" "PoolThreadCache MemoryRegionCache Entry" "$NETTY_CACHE_ENTRY"
    echo ""
    # Recommended flag if too many direct arenas
    if [ "$NETTY_DIRECT_ARENAS" -gt 4 ] 2>/dev/null; then
      echo "  ℹ  NOTE: PoolArena DirectArena count > 4. Consider: -Dio.netty.allocator.numDirectArenas=4"
      RECOMMENDATIONS="${RECOMMENDATIONS}  • -Dio.netty.allocator.numDirectArenas=4\n"
    fi
  fi

  # ── Tomcat ─────────────────────────────────────────────────────────────────
  if [ "$HAS_TOMCAT" = "1" ]; then
    echo "  ── Tomcat ───────────────────────────────────────────────────────────────────"
    TC_NIOCHAN=$(count_class  'NioChannel\b')
    TC_SOCKBUF=$(count_class  'SocketBufferHandler\b')
    printf "  %-40s : %d\n" "NioChannel"            "$TC_NIOCHAN"
    printf "  %-40s : %d\n" "SocketBufferHandler"   "$TC_SOCKBUF"
    echo ""
  fi

  # ── SSL/TLS ────────────────────────────────────────────────────────────────
  if [ "$HAS_SSL" = "1" ]; then
    echo "  ── SSL/TLS ──────────────────────────────────────────────────────────────────"
    SSL_ENGINE=$(count_class 'SSLEngineImpl|SSLEngine\b')
    printf "  %-40s : %d\n" "SSLEngine(Impl)" "$SSL_ENGINE"
    echo ""
  fi

  # ── Kafka ──────────────────────────────────────────────────────────────────
  if [ "$HAS_KAFKA" = "1" ]; then
    echo "  ── Kafka ────────────────────────────────────────────────────────────────────"
    KAFKA_NET=$(count_class   'NetworkClient\b')
    KAFKA_SEL=$(count_class   'kafka.*Selector\b')
    KAFKA_CHAN=$(count_class   'KafkaChannel\b')
    printf "  %-40s : %d\n" "NetworkClient"  "$KAFKA_NET"
    printf "  %-40s : %d\n" "Selector"       "$KAFKA_SEL"
    printf "  %-40s : %d\n" "KafkaChannel"   "$KAFKA_CHAN"
    echo ""
  fi

  # ── Redis ──────────────────────────────────────────────────────────────────
  if [ "$HAS_REDIS" = "1" ]; then
    echo "  ── Redis ────────────────────────────────────────────────────────────────────"
    REDIS_CONN=$(count_class 'jedis.*Connection|lettuce.*Connection|redisson.*Connection')
    printf "  %-40s : %d\n" "Redis Connections" "$REDIS_CONN"
    echo ""
  fi

  # ── OkHttp ─────────────────────────────────────────────────────────────────
  if [ "$HAS_OKHTTP" = "1" ]; then
    echo "  ── OkHttp ───────────────────────────────────────────────────────────────────"
    OKHTTP_CONN=$(count_class 'okhttp.*Connection\b')
    OKHTTP_CALL=$(count_class 'RealCall\b')
    printf "  %-40s : %d\n" "Connection"  "$OKHTTP_CONN"
    printf "  %-40s : %d\n" "RealCall"    "$OKHTTP_CALL"
    echo ""
  fi

  # ── Tarantool ──────────────────────────────────────────────────────────────
  if [ "$HAS_TARANTOOL" = "1" ]; then
    echo "  ── Tarantool ────────────────────────────────────────────────────────────────"
    TARA_CONN=$(count_class  'tarantool.*Connection\b')
    TARA_CHAN=$(count_class  'tarantool.*Channel\b')
    printf "  %-40s : %d\n" "Connection"  "$TARA_CONN"
    printf "  %-40s : %d\n" "Channel"     "$TARA_CHAN"
    echo ""
  fi

  # ── gRPC ───────────────────────────────────────────────────────────────────
  if [ "$HAS_GRPC" = "1" ]; then
    echo "  ── gRPC ─────────────────────────────────────────────────────────────────────"
    GRPC_STREAM=$(count_class 'grpc.*Stream\b')
    GRPC_HANDLER=$(count_class 'NettyClientHandler\b')
    printf "  %-40s : %d\n" "Stream"              "$GRPC_STREAM"
    printf "  %-40s : %d\n" "NettyClientHandler"  "$GRPC_HANDLER"
    echo ""
  fi

  # ── JDK NIO (always shown) ─────────────────────────────────────────────────
  echo "  ── JDK NIO ──────────────────────────────────────────────────────────────────"
  NIO_BUFCACHE=$(count_class  'BufferCache\b')
  NIO_SOCKCHAN=$(count_class  'SocketChannelImpl\b')
  NIO_FILECHAN=$(count_class  'FileChannelImpl\b')
  NIO_NATIVEBUF=$(count_class 'NativeBuffer\b')
  NIO_DBB=$(count_class       'DirectByteBuffer\b')
  printf "  %-40s : %d\n" "BufferCache"         "$NIO_BUFCACHE"
  printf "  %-40s : %d\n" "SocketChannelImpl"   "$NIO_SOCKCHAN"
  printf "  %-40s : %d\n" "FileChannelImpl"     "$NIO_FILECHAN"
  printf "  %-40s : %d\n" "NativeBuffer"        "$NIO_NATIVEBUF"
  printf "  %-40s : %d\n" "DirectByteBuffer (total count)" "$NIO_DBB"
  echo ""

  # ── APM ────────────────────────────────────────────────────────────────────
  APM_ZOHO=$(count_class      'zoho\.instrument')
  APM_NEWRELIC=$(count_class  'com\.newrelic')
  APM_DATADOG=$(count_class   'datadog\.')
  APM_OTEL=$(count_class      'opentelemetry\.')
  APM_TOTAL=$(( APM_ZOHO + APM_NEWRELIC + APM_DATADOG + APM_OTEL ))
  if [ "$APM_TOTAL" -gt 0 ]; then
    echo "  ── APM ──────────────────────────────────────────────────────────────────────"
    [ "$APM_ZOHO"     -gt 0 ] && printf "  %-40s : %d\n" "zoho.instrument"   "$APM_ZOHO"
    [ "$APM_NEWRELIC" -gt 0 ] && printf "  %-40s : %d\n" "newrelic"          "$APM_NEWRELIC"
    [ "$APM_DATADOG"  -gt 0 ] && printf "  %-40s : %d\n" "datadog"           "$APM_DATADOG"
    [ "$APM_OTEL"     -gt 0 ] && printf "  %-40s : %d\n" "opentelemetry"     "$APM_OTEL"
    echo ""
  fi
fi

echo ""
echo "══════════════════════════════════════════════════════════════════════════════════"
echo "  Analysis complete."
echo "══════════════════════════════════════════════════════════════════════════════════"
