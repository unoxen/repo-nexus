#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/markdown.sh — Title/summary extraction & link rewriting
# =============================================================================

if [ "${RNEX_LLM_WIKI_MARKDOWN_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_MARKDOWN_SH_SOURCED=1

# Unified Markdown link / wikilink / image AWK tokenizer reused by strip and rewrite modes.
_WIKI_AWK_MD_TOKENIZE='
function md_tokenize(str, mode,   out, rem, p, p2, p3, is_img, before, content, target, label, p_close, text, alt_txt) {
  while (match(str, /!\[[^][]+\]\([^()]+\)/)) {
    alt_txt = substr(str, RSTART + 2, RLENGTH - 2)
    sub(/\]\([^()]*\)$/, "", alt_txt)
    str = substr(str, 1, RSTART - 1) alt_txt substr(str, RSTART + RLENGTH)
  }
  out = ""; rem = str
  while (rem != "") {
    p = index(rem, "[")
    if (p == 0) {
      if (mode == "strip") out = out rem
      else if (rem != "") md_emit("T", rem, "")
      break
    }
    is_img = 0
    if (p > 1 && substr(rem, p - 1, 1) == "!") { before = substr(rem, 1, p - 2); is_img = 1 }
    else before = substr(rem, 1, p - 1)
    if (before != "") {
      if (mode == "strip") out = out before; else md_emit("T", before, "")
    }
    rem = substr(rem, p)

    if (substr(rem, 1, 2) == "[[") {
      p2 = index(rem, "]]")
      if (p2 > 0) {
        content = substr(rem, 3, p2 - 3); p3 = index(content, "|")
        if (p3 > 0) { target = substr(content, 1, p3 - 1); label = substr(content, p3 + 1) }
        else { target = content; label = content }
        if (mode == "strip") out = out label; else md_emit("W", target, label)
        rem = substr(rem, p2 + 2); continue
      }
    }

    p_close = index(substr(rem, 2), "]")
    if (p_close > 0 && substr(rem, 1 + p_close, 2) == "](") {
      text = substr(rem, 2, p_close - 1)
      if (index(text, "[") == 0) {
        p3 = index(substr(rem, 1 + p_close + 2), ")")
        if (p3 > 0) {
          target = substr(rem, 1 + p_close + 2, p3 - 1)
          if (mode == "strip") out = out text
          else md_emit(is_img ? "I" : "L", text, target)
          rem = substr(rem, 1 + p_close + 2 + p3); continue
        }
      }
    }

    if (mode == "strip") out = out (is_img ? "![" : "[")
    else md_emit("T", (is_img ? "![" : "["), "")
    rem = substr(rem, 2)
  }
  return out
}
'

strip_markdown_links() {
  _raw_str="$1"
  [ -n "$_raw_str" ] || return 0
  case "$_raw_str" in
    *'['*) ;;
    *) printf '%s\n' "$_raw_str"; return 0 ;;
  esac
  printf '%s\n' "$_raw_str" | LC_ALL=C awk "${_WIKI_AWK_MD_TOKENIZE}"'
    function md_emit(t, a, b) {}
    { print md_tokenize($0, "strip") }
  '
}

resolve_wiki_up_prefix() {
  _rup_prefix="${RNEX_WIKI_UP_PREFIX:-}"
  if [ -z "$_rup_prefix" ] && command -v compute_upward_rel_prefix >/dev/null 2>&1; then
    _rup_prefix="$(compute_upward_rel_prefix "$RNEX_WIKI_REL_DIR")"
  fi
  printf '%s\n' "${_rup_prefix:-../../}"
}

extract_markdown_title_and_summary() {
  _file="$1"; _fallback="$2"
  _max_len="${3:-${RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH:-100}}"
  case "$_max_len" in ''|*[!0-9]*|0) _max_len=100 ;; esac

  _is_md=0
  case "$_file" in
    *.md|*.MD|*.mdx|*.MDX|*.markdown|*.MARKDOWN) _is_md=1 ;;
    *.png|*.PNG|*.jpg|*.JPG|*.jpeg|*.JPEG|*.gif|*.GIF|*.webp|*.WEBP|*.ico|*.ICO|*.bmp|*.BMP|*.tiff|*.TIFF|*.pdf|*.PDF|*.zip|*.ZIP|*.tar|*.TAR|*.gz|*.GZ|*.tgz|*.TGZ|*.bz2|*.BZ2|*.xz|*.XZ|*.7z|*.7Z|*.rar|*.RAR|*.woff|*.WOFF|*.woff2|*.WOFF2|*.ttf|*.TTF|*.otf|*.OTF|*.eot|*.EOT|*.mp3|*.MP3|*.mp4|*.MP4|*.wav|*.WAV|*.ogg|*.OGG|*.webm|*.WEBM|*.mov|*.MOV|*.avi|*.AVI|*.wasm|*.WASM|*.o|*.a|*.so|*.dylib|*.dll|*.DLL|*.exe|*.EXE|*.bin|*.BIN|*.pyc|*.class|*.jar|*.JAR|*.db|*.DB|*.sqlite|*.sqlite3)
      printf '%s|\n' "$_fallback"; return 0 ;;
  esac

  LC_ALL=C tr '\000' '\001' < "$_file" | LC_ALL=C _BWE_DEF_TITLE="$_fallback" awk -v is_md="$_is_md" -v max_len="$_max_len" "
    ${RNEX_WIKI_AWK_LIB}
    BEGIN { def_title = ENVIRON[\"_BWE_DEF_TITLE\"]; in_frontmatter = 0; in_code = 0; title = \"\"; summary = \"\"; max_lvl = 0 }
    function clean_line(s) {
      gsub(/\r/, \"\", s); gsub(/[\001-\037\177|]/, \" \", s)
      s = sanitize_utf8(s); gsub(/  +/, \" \", s); sub(/^ +/, \"\", s); sub(/ +\$/, \"\", s)
      return s
    }
    function is_readable(s) { return (s ~ /[a-zA-Z0-9]/) }
    function visible_len(s,   tmp) {
      tmp = s
      while (match(tmp, /\]\([^()]*\)/)) tmp = substr(tmp, 1, RSTART) substr(tmp, RSTART + RLENGTH)
      return length(tmp)
    }
    /[\001-\010\013\014\016-\037\177]/ { if (is_md == 0) { summary = \"\"; exit } }
    is_md == 1 {
      if (NR == 1 && /^---[[:space:]]*\$/) { in_frontmatter = 1; next }
      if (in_frontmatter == 1) { if (/^(---|\.\.\.)[[:space:]]*\$/) in_frontmatter = 0; next }
      if (/^[[:space:]]*(\`\`\`|~~~)/) { in_code = !in_code; next }
      if (in_code == 1) next
      if (/^[[:space:]]*#+[[:space:]]+/) {
        line = \$0; sub(/^[[:space:]]*/, \"\", line); match(line, /^#+/); lvl = RLENGTH
        sub(/^#+[[:space:]]+/, \"\", line); sub(/[[:space:]]+#+[[:space:]]*\$/, \"\", line)
        line = clean_line(line)
        if (is_readable(line)) {
          if (lvl == 1 && title == \"\") {
            t_line = line; gsub(/[*]/, \" \", t_line); t_line = clean_line(t_line)
            if (t_line != \"\") title = t_line
          }
          hdr_cnt[lvl]++; hdrs[lvl, hdr_cnt[lvl]] = line; if (lvl > max_lvl) max_lvl = lvl
        }
      }
      next
    }
    is_md == 0 {
      if (NR == 1 && /^#!/) next
      if (/^[[:space:]]*#[[:space:]]*shellcheck[[:space:]]/) next
      if (/^[[:space:]]*#[[:space:]]*(include|define|undef|ifdef|ifndef|if|elif|else|endif|pragma|error|line)([[:space:]<\"(]|\$)/) next
      if (/^[[:space:]]*#/) {
        line = \$0; sub(/^[[:space:]]*#+[[:space:]]*/, \"\", line); sub(/[[:space:]]*#+[[:space:]]*\$/, \"\", line)
        line = clean_line(line)
        if (is_readable(line)) {
          summary = (summary == \"\") ? line : (summary \" \" line)
          if (visible_len(summary) >= (max_len + 0)) exit
        }
      }
    }
    END {
      if (title == \"\") title = def_title
      if (is_md == 1) {
        for (l = 1; l <= max_lvl; l++) {
          c = hdr_cnt[l] + 0
          for (i = 1; i <= c; i++) {
            h = hdrs[l, i]; summary = (summary == \"\") ? h : (summary \" \" h)
            if (visible_len(summary) >= (max_len + 0)) break
          }
          if (visible_len(summary) >= (max_len + 0)) break
        }
      }
      printf \"%s|%s\n\", title, summary
    }
  "
}

_resolve_existing_doc_target() {
  _red_ws="$1"; _red_base="$2"; _red_cand="$3"
  _red_norm="$(normalize_relative_path "$_red_base" "$_red_cand")" || return 1
  _red_ws_canon="$(cd -P -- "$_red_ws" 2>/dev/null && pwd -P)" || return 1
  if _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}"; then
    printf '%s\n' "$_red_norm"; return 0
  elif [ -d "${_red_ws}/${_red_norm}" ] && [ ! -L "${_red_ws}/${_red_norm}" ]; then
    _red_d_canon="$(cd -P -- "${_red_ws}/${_red_norm}" 2>/dev/null && pwd -P || true)"
    case "$_red_d_canon" in "${_red_ws_canon}"/?*) printf '%s\n' "$_red_norm"; return 0 ;; esac
  fi
  if _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}.md"; then
    printf '%s.md\n' "$_red_norm"; return 0
  elif _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}/README.md"; then
    printf '%s/README.md\n' "$_red_norm"; return 0
  fi
  return 1
}

rewrite_markdown_links_in_summary() {
  _raw_sum="$1"; _source_rel="$2"; _ws_root="$3"
  _up_prefix="${4:-../../}"; _mode="${5:-rewrite}"; _from_wiki="${6:-0}"
  [ -n "$_raw_sum" ] || return 0
  case "$_raw_sum" in
    *'['*) ;;
    *) printf '%s\n' "$_raw_sum"; return 0 ;;
  esac

  case "$_source_rel" in */*) _source_dir="${_source_rel%/*}" ;; *) _source_dir="" ;; esac
  _out=""
  _tokens="$(printf '%s\n' "$_raw_sum" | LC_ALL=C awk "${_WIKI_AWK_MD_TOKENIZE}"'
    BEGIN { RS = ""; FS = "\n" }
    function md_emit(type, a, b) { gsub(/\t/, " ", a); gsub(/\t/, " ", b); printf "%s\t%s\t%s\n", type, a, b }
    { md_tokenize($0, "emit") }
  ')"

  _tab="$(printf '\t')"
  while IFS= read -r _tok_line; do
    [ -n "$_tok_line" ] || continue
    _type="${_tok_line%%"$_tab"*}"; _tok_rest="${_tok_line#*"$_tab"}"
    _a="${_tok_rest%%"$_tab"*}";     _b="${_tok_rest#*"$_tab"}"
    case "$_type" in
      T|I) _out="${_out}${_a}" ;;
      W)
        _w_target="$_a"; _w_label="$_b"
        case "$_w_target" in
          ''|*..*|/*|*\\*) _out="${_out}${_w_label}" ;;
          *)
            if [ "$_mode" = "strip" ] || [ "$_mode" = "delete" ] || [ "$_mode" = "unlink" ]; then
              _out="${_out}${_w_label}"
            elif [ -f "${_ws_root}/${RNEX_WIKI_REL_DIR:-.rnex/wiki}/${_w_target}.md" ]; then
              _out="${_out}[[${_w_target}|${_w_label}]]"
            elif _wiki_assert_contained_file "$_ws_root" "${_ws_root}/${_w_target}.md"; then
              _out="${_out}[${_w_label}](${_up_prefix}${_w_target}.md)"
            else
              _out="${_out}${_w_label}"
            fi
            ;;
        esac
        ;;
      L)
        _text="$_a"; _target="$_b"
        [ -n "$_target" ] || { _out="${_out}${_text}"; continue; }
        if [ "$_mode" = "strip" ] || [ "$_mode" = "delete" ] || [ "$_mode" = "unlink" ]; then
          case "$_target" in
            http://*|https://*|mailto:*|ftp://*|//*) _out="${_out}[${_text}](${_target})" ;;
            *) _out="${_out}${_text}" ;;
          esac
          continue
        fi
        case "$_target" in
          http://*|https://*|mailto:*|ftp://*|//*) _out="${_out}[${_text}](${_target})" ;;
          \#*) _out="${_out}[${_text}](${_up_prefix}${_source_rel}${_target})" ;;
          *)
            _target_path="${_target%%[#?]*}"; _target_extra="${_target#"$_target_path"}"; _resolved=""
            if [ "$_from_wiki" = "1" ]; then
              case "$_target_path" in
                "${_up_prefix}"*) _resolved="$(_resolve_existing_doc_target "$_ws_root" "" "${_target_path#"$_up_prefix"}" || true)" ;;
              esac
            fi
            [ -n "$_resolved" ] || _resolved="$(_resolve_existing_doc_target "$_ws_root" "$_source_dir" "$_target_path" || true)"
            if [ -z "$_resolved" ] && [ "$_from_wiki" != "1" ]; then
              case "$_target_path" in
                "${_up_prefix}"*) _resolved="$(_resolve_existing_doc_target "$_ws_root" "" "${_target_path#"$_up_prefix"}" || true)" ;;
              esac
            fi
            if [ -n "$_resolved" ]; then
              _out="${_out}[${_text}](${_up_prefix}${_resolved}${_target_extra})"
            else
              _out="${_out}${_text}"
            fi
            ;;
        esac
        ;;
    esac
  done <<EOF
$_tokens
EOF
  printf '%s\n' "$_out"
}

build_wiki_entry_line() {
  _bwe_rel="$1"; _bwe_up="$2"; _bwe_mode="${3:-rewrite}"
  _bwe_max_len="${4:-${RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH:-100}}"
  _bwe_abs="${RNEX_WORKSPACE_ROOT}/${_bwe_rel}"

  _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "$_bwe_abs" || return 1

  _bwe_meta="$(extract_markdown_title_and_summary "$_bwe_abs" "${_bwe_rel##*/}" "$_bwe_max_len")"
  _bwe_raw_title="${_bwe_meta%%|*}"
  _bwe_raw_summary="${_bwe_meta#*|}"

  case "$_bwe_raw_title" in
    ' '*|*' '|*'  '*|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789\ .,:/_-]*)
      _bwe_title="$(sanitize_markdown_summary "$(strip_markdown_links "$_bwe_raw_title")" 140)"
      _bwe_title="$(printf '%s' "$_bwe_title" | LC_ALL=C tr -d '[]*')"
      ;;
    *)
      if [ "${#_bwe_raw_title}" -le 140 ]; then
        _bwe_title="$_bwe_raw_title"
      else
        _bwe_title="$(sanitize_markdown_summary "$_bwe_raw_title" 140)"
      fi
      ;;
  esac
  [ -n "$_bwe_title" ] || _bwe_title="${_bwe_rel##*/}"

  _bwe_summary=""
  if [ -n "$_bwe_raw_summary" ]; then
    case "$_bwe_raw_summary" in
      *'['*)
        _bwe_summary="$(rewrite_markdown_links_in_summary "$_bwe_raw_summary" "$_bwe_rel" "$RNEX_WORKSPACE_ROOT" "$_bwe_up" "$_bwe_mode")"
        _bwe_summary="$(sanitize_markdown_summary "$_bwe_summary" "$_bwe_max_len")"
        ;;
      *)
        _bwe_summary="$(sanitize_markdown_summary "$_bwe_raw_summary" "$_bwe_max_len")"
        ;;
    esac
  fi

  if [ -n "$_bwe_summary" ]; then
    printf -- '- **[%s](%s%s)** (`%s`) — %s\n' "$_bwe_title" "$_bwe_up" "$_bwe_rel" "$_bwe_rel" "$_bwe_summary"
  else
    printf -- '- **[%s](%s%s)** (`%s`)\n' "$_bwe_title" "$_bwe_up" "$_bwe_rel" "$_bwe_rel"
  fi
}
