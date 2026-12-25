#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/json.sh — Pure POSIX YAML-to-JSON AST & sequence-records serializer
# ============================================================================

# shellcheck disable=SC2016
_RNEX_YAML_AWK_TO_JSON='
function fail(ln, msg) { ERR = 1; EMSG = sprintf("YAML error (line %d): %s", ln, msg); exit 1 }
function mk_node(t, v,    id) {
  id = ++NC; NT[id] = t; NV[id] = v; ML[id] = 0; SL[id] = 0
  if (t == "scalar") { NRV[id] = LAST_RAW; NST[id] = LAST_SCALAR_KIND }
  return id
}
function map_put(mid, k, rk, cid,    n) {
  if ((mid SUBSEP k) in MKI) { MC[mid, MKI[mid, k]] = cid; return }
  n = ++ML[mid]; MK[mid, n] = k; MRK[mid, n] = rk; MC[mid, n] = cid; MKI[mid, k] = n; MRKI[mid, rk] = n
}
function seq_push(sid, cid) { SC[sid, ++SL[sid]] = cid }
function j_esc(c) { return (c in ESC) ? ESC[c] : c }
function j_plain(s,    i, n, o) { n = length(s); o = ""; for (i = 1; i <= n; i++) o = o j_esc(substr(s, i, 1)); return DQ o DQ }

function hex4_to_int(h,    i, d, v) {
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
    if (d < 0) return -1
    v = v * 16 + d
  }
  return v
}

function j_dquote(raw, ln,    n, inn, m, i, c, e, h, hv, o, ro) {
  n = length(raw)
  if (n < 2 || substr(raw, 1, 1) != DQ || substr(raw, n, 1) != DQ) fail(ln, "unterminated double-quoted string")
  inn = substr(raw, 2, n - 2); m = length(inn); o = ""; ro = ""
  for (i = 1; i <= m; i++) {
    c = substr(inn, i, 1)
    if (c == BS) {
      if (i == m) fail(ln, "unterminated escape")
      i++; e = substr(inn, i, 1)
      if (e == DQ) { o = o BS DQ; ro = ro DQ }
      else if (e == BS) { o = o BS BS; ro = ro BS }
      else if (e == "/") { o = o "/"; ro = ro "/" }
      else if (e == "b") { o = o BS "b"; ro = ro sprintf("%c", 8) }
      else if (e == "f") { o = o BS "f"; ro = ro sprintf("%c", 12) }
      else if (e == "n") { o = o BS "n"; ro = ro "\n" }
      else if (e == "r") { o = o BS "r"; ro = ro "\r" }
      else if (e == "t") { o = o BS "t"; ro = ro "\t" }
      else if (e == "0") {
        if (OUT_MODE == "seq_records") fail(ln, "NUL byte not allowed")
        o = o "\\u0000"
      }
      else if (e == " ") { o = o " "; ro = ro " " }
      else if (e == "u") {
        h = substr(inn, i + 1, 4)
        if (length(h) != 4 || h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) fail(ln, "invalid \\uXXXX escape")
        o = o "\\u" h
        hv = hex4_to_int(h)
        if (hv == 0) {
          if (OUT_MODE == "seq_records") fail(ln, "NUL byte not allowed")
        } else if (hv < 128) {
          ro = ro sprintf("%c", hv)
        } else if (hv < 2048) {
          ro = ro sprintf("%c%c", 192 + int(hv / 64), 128 + (hv % 64))
        } else if (hv < 55296 || hv > 57343) {
          ro = ro sprintf("%c%c%c", 224 + int(hv / 4096), 128 + (int(hv / 64) % 64), 128 + (hv % 64))
        } else {
          ro = ro "\\u" h
        }
        i += 4
      } else fail(ln, "unsupported escape " BS e)
    } else if (c == DQ) fail(ln, "unexpected quote in double-quoted string")
    else { o = o j_esc(c); ro = ro c }
  }
  LAST_RAW = ro
  return DQ o DQ
}

function j_squote(raw, ln,    n, inn, m, i, c, o, ro) {
  n = length(raw)
  if (n < 2 || substr(raw, 1, 1) != SQ || substr(raw, n, 1) != SQ) fail(ln, "unterminated single-quoted string")
  inn = substr(raw, 2, n - 2); m = length(inn); o = ""; ro = ""
  for (i = 1; i <= m; i++) {
    c = substr(inn, i, 1)
    if (c == SQ) {
      if (i < m && substr(inn, i + 1, 1) == SQ) { i++; o = o SQ; ro = ro SQ }
      else fail(ln, "unexpected quote in single-quoted string")
    } else { o = o j_esc(c); ro = ro c }
  }
  LAST_RAW = ro
  return DQ o DQ
}

function parse_key(raw, ln,    k, fc) {
  k = trim(raw); if (k == "") fail(ln, "empty key")
  fc = substr(k, 1, 1)
  if (fc == DQ) return j_dquote(k, ln)
  if (fc == SQ) return j_squote(k, ln)
  if (k == "<<" || fc == "&" || fc == "*" || fc == "!" || fc == "{" || fc == "[" || fc == "}" || fc == "]") {
    fail(ln, "unsupported YAML key: " k)
  }
  LAST_RAW = k
  return j_plain(k)
}

function parse_scalar(raw, ln,    v, fc) {
  v = trim(raw); fc = substr(v, 1, 1)
  if (fc == DQ) { LAST_SCALAR_KIND = "str"; return j_dquote(v, ln) }
  if (fc == SQ) { LAST_SCALAR_KIND = "str"; return j_squote(v, ln) }
  if (fc == "&" || fc == "*" || fc == "!") fail(ln, "unsupported YAML anchor/alias/tag: " v)
  if (v ~ /^[|>]([-+0-9]*)?([ \t].*)?$/) fail(ln, "unsupported multiline block scalar: " v)
  if (fc == "}" || fc == "]") fail(ln, "unexpected closing delimiter: " fc)
  if (v == "true" || v == "True" || v == "TRUE") { LAST_SCALAR_KIND = "bool"; LAST_RAW = "true"; return "true" }
  if (v == "false" || v == "False" || v == "FALSE") { LAST_SCALAR_KIND = "bool"; LAST_RAW = "false"; return "false" }
  if (v == "null" || v == "Null" || v == "NULL" || v == "~") { LAST_SCALAR_KIND = "null"; LAST_RAW = ""; return "null" }
  if (v ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/) { LAST_SCALAR_KIND = "num"; LAST_RAW = v; return v }
  if (find_colon(v) != 0) fail(ln, "invalid nested colon or unclosed quote: " v)
  LAST_SCALAR_KIND = "str"; LAST_RAW = v
  return j_plain(v)
}

function split_flow(inn, out_arr, ln,    n, i, c, sq, dq, d, st, cnt, exp_stk) {
  n = length(inn); sq = 0; dq = 0; d = 0; st = 1; cnt = 0
  for (i = 1; i <= n; i++) {
    c = substr(inn, i, 1)
    if (sq) { if (c == SQ) { if (substr(inn, i + 1, 1) == SQ) i++; else sq = 0 } continue }
    if (dq) { if (c == BS) i++; else if (c == DQ) dq = 0; continue }
    if (c == SQ) sq = 1
    else if (c == DQ) dq = 1
    else if (c == "{") exp_stk[++d] = "}"
    else if (c == "[") exp_stk[++d] = "]"
    else if (c == "}" || c == "]") {
      if (d <= 0 || exp_stk[d] != c) fail(ln, "mismatched brackets/braces in flow collection")
      d--
    } else if (c == "," && d == 0) {
      out_arr[++cnt] = substr(inn, st, i - st); st = i + 1
    }
  }
  if (sq || dq || d != 0) fail(ln, "unclosed quote or flow collection")
  out_arr[++cnt] = substr(inn, st, n - st + 1)
  return cnt
}

function parse_flow(expr, ln,    n, i, c, sq, dq, d, fc, inn, id, cnt, seg, cp, rk, rkr, rv, estk, items) {
  expr = trim(expr); n = length(expr); fc = substr(expr, 1, 1)
  sq = 0; dq = 0; d = 0
  for (i = 1; i <= n; i++) {
    c = substr(expr, i, 1)
    if (sq) { if (c == SQ) { if (substr(expr, i + 1, 1) == SQ) i++; else sq = 0 } continue }
    if (dq) { if (c == BS) i++; else if (c == DQ) dq = 0; continue }
    if (c == SQ) sq = 1
    else if (c == DQ) dq = 1
    else if (c == "{") estk[++d] = "}"
    else if (c == "[") estk[++d] = "]"
    else if (c == "}" || c == "]") {
      if (d <= 0 || estk[d] != c) fail(ln, "mismatched brackets/braces")
      d--; if (d == 0 && i < n) fail(ln, "unexpected trailing content after flow collection")
    }
  }
  if (sq || dq || d != 0) fail(ln, "unclosed flow collection or quote")

  inn = trim(substr(expr, 2, n - 2))
  if (fc == "[") {
    id = mk_node("seq", "")
    if (inn == "") return id
    cnt = split_flow(inn, items, ln)
    for (i = 1; i <= cnt; i++) {
      seg = trim(items[i])
      if (seg == "") { if (i == cnt && cnt > 1) continue; fail(ln, "empty array element") }
      c = substr(seg, 1, 1)
      seq_push(id, (c == "{" || c == "[") ? parse_flow(seg, ln) : mk_node("scalar", parse_scalar(seg, ln)))
    }
    return id
  }
  id = mk_node("map", "")
  if (inn == "") return id
  cnt = split_flow(inn, items, ln)
  for (i = 1; i <= cnt; i++) {
    seg = trim(items[i])
    if (seg == "") { if (i == cnt && cnt > 1) continue; fail(ln, "empty map entry") }
    cp = find_colon(seg); if (cp <= 0) fail(ln, "expected key: value in flow map")
    rk = parse_key(substr(seg, 1, cp - 1), ln); rkr = LAST_RAW; rv = trim(substr(seg, cp + 1))
    if (rv == "") { LAST_RAW = ""; LAST_SCALAR_KIND = "null"; map_put(id, rk, rkr, mk_node("scalar", "null")) }
    else {
      c = substr(rv, 1, 1)
      map_put(id, rk, rkr, (c == "{" || c == "[") ? parse_flow(rv, ln) : mk_node("scalar", parse_scalar(rv, ln)))
    }
  }
  return id
}

function push_stk(nid, col, pcol, indless) {
  SP++; SN[SP] = nid; SI[SP] = col; SPI[SP] = pcol; SIL[SP] = indless
}

function add_map_entry(mid, mcol, entry, ln,    cp, kj, kr, rv, fc, pid) {
  cp = find_colon(entry)
  if (cp < 0) fail(ln, "unterminated quote in mapping")
  if (cp == 0) fail(ln, "expected key: value mapping")
  kj = parse_key(substr(entry, 1, cp - 1), ln)
  kr = LAST_RAW
  rv = trim(substr(entry, cp + 1))
  if (rv == "") { pid = mk_node("pending", ""); map_put(mid, kj, kr, pid); push_stk(pid, -1, mcol, 0); return }
  fc = substr(rv, 1, 1)
  if (fc == "{" || fc == "[") map_put(mid, kj, kr, parse_flow(rv, ln))
  else map_put(mid, kj, kr, mk_node("scalar", parse_scalar(rv, ln)))
}

function check_rec_val(val) {
  if (index(val, "\n") > 0 || index(val, "\r") > 0 || index(val, "\037") > 0) {
    print "YAML error: control character not allowed in sequence record"
    exit 1
  }
}

function render(id, depth,    t, n, i, pad, cpad, o) {
  t = NT[id]
  if (t == "scalar") return NV[id]
  if (t == "pending") return "null"
  pad = ""; for (i = 1; i <= depth; i++) pad = pad "  "
  cpad = pad "  "
  if (t == "map") {
    n = ML[id]; if (n == 0) return "{}"
    o = "{\n"
    for (i = 1; i <= n; i++) o = o cpad MK[id, i] ": " render(MC[id, i], depth + 1) (i < n ? "," : "") "\n"
    return o pad "}"
  }
  n = SL[id]; if (n == 0) return "[]"
  o = "[\n"
  for (i = 1; i <= n; i++) o = o cpad render(SC[id, i], depth + 1) (i < n ? "," : "") "\n"
  return o pad "]"
}

BEGIN {
  SQ = "\047"; DQ = "\""; BS = "\\"
  for (_i = 1; _i <= 31; _i++) {
    _c = sprintf("%c", _i)
    if (_i == 8) ESC[_c] = BS "b"
    else if (_i == 9) ESC[_c] = BS "t"
    else if (_i == 10) ESC[_c] = BS "n"
    else if (_i == 12) ESC[_c] = BS "f"
    else if (_i == 13) ESC[_c] = BS "r"
    else ESC[_c] = sprintf("\\u%04x", _i)
  }
  ESC[DQ] = BS DQ; ESC[BS] = BS BS
  OUT_MODE = ENVIRON["_RNEX_YAML_OUT_MODE"]
  LAST_RAW = ""; LAST_SCALAR_KIND = ""
  ERR = 0; NC = 0; ROOT = 0; LOCKED = 0; SP = 0
}

{
  cl = strip_comment($0); if (cl == "") next
  match(cl, /^[ \t]*/); ind = RLENGTH; ws = substr(cl, 1, ind); tr = substr(cl, ind + 1)
  if (tr == "") next
  if (ws ~ /\t/) fail(NR, "tab characters are not allowed in indentation")
  if (LOCKED) fail(NR, "unexpected content after flow root")

  if (SP == 0) {
    fc = substr(tr, 1, 1)
    if (fc == "{" || fc == "[") { ROOT = parse_flow(tr, NR); LOCKED = 1; next }
    if (is_seq_line(tr)) { ROOT = mk_node("seq", ""); push_stk(ROOT, ind, -1, 0) }
    else if (find_colon(tr) > 0) { ROOT = mk_node("map", ""); push_stk(ROOT, ind, -1, 0) }
    else fail(NR, "expected YAML mapping, sequence, or flow object")
  }

  while (SP >= 1 && NT[SN[SP]] == "pending") {
    pn = SN[SP]; pi = SPI[SP]
    if (ind > pi) { NT[pn] = is_seq_line(tr) ? "seq" : "map"; SI[SP] = ind; break }
    if (ind == pi && is_seq_line(tr) && SP > 1 && NT[SN[SP - 1]] == "map") {
      NT[pn] = "seq"; SI[SP] = ind; SIL[SP] = 1; break
    }
    NT[pn] = "scalar"; NV[pn] = "null"; NRV[pn] = ""; NST[pn] = "null"; SP--
  }

  while (SP > 1) {
    if (ind < SI[SP] || (ind == SI[SP] && SIL[SP] == 1 && !is_seq_line(tr))) SP--
    else break
  }

  if (ind != SI[SP]) fail(NR, sprintf("inconsistent indentation (got %d, expected %d)", ind, SI[SP]))
  cid = SN[SP]

  if (NT[cid] == "map") {
    if (is_seq_line(tr)) fail(NR, "unexpected sequence item inside mapping")
    add_map_entry(cid, ind, tr, NR); next
  }

  if (!is_seq_line(tr)) fail(NR, "expected sequence item (-)")
  rest = substr(tr, 2); match(rest, /^[ \t]*/); dws = RLENGTH; item = substr(rest, dws + 1)
  if (item == "") { pn = mk_node("pending", ""); seq_push(cid, pn); push_stk(pn, -1, ind, 0); next }
  fc = substr(item, 1, 1)
  if (fc == "{" || fc == "[") { seq_push(cid, parse_flow(item, NR)); next }
  icp = find_colon(item)
  if (icp < 0) fail(NR, "unterminated quote in sequence item")
  if (icp > 0) {
    if (substr(rest, 1, dws) ~ /\t/) fail(NR, "tab characters are not allowed after -")
    im = mk_node("map", ""); seq_push(cid, im)
    push_stk(im, ind + 1 + dws, ind, 0); add_map_entry(im, ind + 1 + dws, item, NR); next
  }
  seq_push(cid, mk_node("scalar", parse_scalar(item, NR)))
}

END {
  if (ERR) { print EMSG; exit 1 }
  if (OUT_MODE == "seq_records") {
    if (ROOT == 0) exit 0
    if (NT[ROOT] != "seq") { print "YAML error: expected sequence"; exit 1 }
    nf = split(ENVIRON["_RNEX_YAML_REC_FIELDS"], RF, "\034")
    for (i = 1; i <= SL[ROOT]; i++) {
      cid = SC[ROOT, i]; ct = NT[cid]
      if (ct == "pending" || (ct == "scalar" && NST[cid] == "null")) {
        print "YAML error: null or empty sequence item"; exit 1
      }
      if (ct == "scalar") {
        check_rec_val(NRV[cid])
        printf "S\037%s\n", NRV[cid]
      } else if (ct == "map") {
        rec = "M"
        for (j = 1; j <= nf; j++) {
          fk = RF[j]
          if ((cid SUBSEP fk) in MRKI) {
            vid = MC[cid, MRKI[cid, fk]]
            if (NT[vid] == "pending" || (NT[vid] == "scalar" && NST[vid] == "null")) {
              rec = rec "\0370\037"
            } else if (NT[vid] == "scalar") {
              check_rec_val(NRV[vid])
              rec = rec "\0371\037" NRV[vid]
            } else {
              printf "YAML error: expected scalar value for field \047%s\047\n", fk
              exit 1
            }
          } else {
            rec = rec "\0370\037"
          }
        }
        printf "%s\n", rec
      } else {
        print "YAML error: unexpected nested sequence item"; exit 1
      }
    }
    exit 0
  }
  if (ROOT == 0) { print "{}"; exit 0 }
  print render(ROOT, 0)
}
'

rnex_yaml_block_to_json() {
  (
    set +e
    _out="$(LC_ALL=C awk "${_RNEX_YAML_AWK_LEX}${_RNEX_YAML_AWK_TO_JSON}")"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      printf '%s[✗]%s %s\n' "${_R:-}" "${_NC:-}" "${_out:-Invalid YAML block}" >&2
      exit 1
    fi
    printf '%s\n' "$_out"
  )
}

rnex_yaml_seq_block_to_records() {
  (
    set +e
    _rysr_sep="$(printf '\034')"
    _rysr_fields=""
    _rysr_cnt=0
    for _rysr_f in "$@"; do
      [ -n "$_rysr_f" ] || continue
      _rysr_cnt=$((_rysr_cnt + 1))
      _rysr_fields="${_rysr_fields:+${_rysr_fields}${_rysr_sep}}$_rysr_f"
    done
    _out="$(LC_ALL=C _RNEX_YAML_OUT_MODE="seq_records" _RNEX_YAML_REC_FIELDS="$_rysr_fields" \
      awk "${_RNEX_YAML_AWK_LEX}${_RNEX_YAML_AWK_TO_JSON}")"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      printf '%s[✗]%s %s\n' "${_R:-}" "${_NC:-}" "${_out:-Invalid YAML sequence block}" >&2
      exit 1
    fi
    [ -n "$_out" ] && printf '%s\n' "$_out"
    exit 0
  )
}
