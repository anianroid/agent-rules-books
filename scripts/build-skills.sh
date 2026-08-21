#!/usr/bin/env bash
set -euo pipefail
LC_ALL=C
export LC_ALL
shopt -s nullglob dotglob

usage() {
  printf 'Usage: %s [--check]\n' "${0##*/}" >&2
}

fail() {
  printf 'build-skills: %s\n' "$*" >&2
  exit 1
}

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)"
ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)"
SKILLS_DIR="$ROOT/skills"
DESCRIPTIONS="$SKILLS_DIR/descriptions.tsv"
CHECK_MODE=0

case "${1:-}" in
  "")
    ;;
  --check)
    CHECK_MODE=1
    ;;
  *)
    usage
    exit 2
    ;;
esac

[ "$#" -le 1 ] || {
  usage
  exit 2
}

[ -f "$DESCRIPTIONS" ] || fail "missing manifest: skills/descriptions.tsv"

validate_sources() {
  local slug description mini full

  while IFS=$'\t' read -r slug description || [ -n "$slug" ]; do
    [ -n "$slug" ] || continue
    [ -n "${description:-}" ] || fail "missing description for slug: $slug"

    mini="$ROOT/$slug/$slug.mini.md"
    full="$ROOT/$slug/$slug.md"

    [ -f "$mini" ] || fail "missing mini file for $slug: $slug/$slug.mini.md"
    [ -f "$full" ] || fail "missing full file for $slug: $slug/$slug.md"
  done < "$DESCRIPTIONS"
}

write_skill() {
  local slug="$1"
  local description="$2"
  local output_dir="$3"
  local skill_dir="$output_dir/$slug"
  local mini="$ROOT/$slug/$slug.mini.md"
  local full="$ROOT/$slug/$slug.md"

  mkdir -p "$skill_dir"

  {
    printf -- '---\n'
    printf 'name: %s\n' "$slug"
    printf 'description: %s\n' "$description"
    printf -- '---\n\n'
    awk 'NR == 1 { skipping = 1; next } skipping && /^[[:space:]]*$/ { next } { skipping = 0; print }' "$mini"
    printf '\n## Complete rule set\n\n'
    printf "For the full rule set behind this skill, read the reference.md file in this skill's directory.\n"
  } > "$skill_dir/SKILL.md"

  cp "$full" "$skill_dir/reference.md"
}

generate_all() {
  local output_dir="$1"
  local slug description

  mkdir -p "$output_dir"

  if [ "$output_dir" != "$SKILLS_DIR" ]; then
    cp "$DESCRIPTIONS" "$output_dir/descriptions.tsv"
  fi

  while IFS=$'\t' read -r slug description || [ -n "$slug" ]; do
    [ -n "$slug" ] || continue
    write_skill "$slug" "$description" "$output_dir"
  done < "$DESCRIPTIONS"
}

expected_paths() {
  local slug description

  printf 'descriptions.tsv\n'
  while IFS=$'\t' read -r slug description || [ -n "$slug" ]; do
    [ -n "$slug" ] || continue
    printf '%s/\n' "$slug"
    printf '%s/SKILL.md\n' "$slug"
    printf '%s/reference.md\n' "$slug"
  done < "$DESCRIPTIONS"
}

actual_paths() {
  local base="$1"
  local path child rel

  [ -d "$base" ] || return 0

  for path in "$base"/*; do
    [ -e "$path" ] || continue
    rel="${path#"$base"/}"
    if [ -d "$path" ]; then
      printf '%s/\n' "$rel"
      for child in "$path"/*; do
        [ -e "$child" ] || continue
        rel="${child#"$base"/}"
        if [ -d "$child" ]; then
          printf '%s/\n' "$rel"
        else
          printf '%s\n' "$rel"
        fi
      done
    else
      printf '%s\n' "$rel"
    fi
  done
}

path_is_expected() {
  local candidate="$1"
  local expected_list="$2"
  local expected

  while IFS= read -r expected; do
    [ "$candidate" = "$expected" ] && return 0
  done < "$expected_list"

  return 1
}

checksums_match() {
  local left="$1"
  local right="$2"
  local left_sum right_sum

  left_sum="$(cksum < "$left")"
  right_sum="$(cksum < "$right")"
  [ "$left_sum" = "$right_sum" ]
}

compare_generated() {
  local expected_dir="$1"
  local tmp_dir="$2"
  local expected_list="$tmp_dir/expected-paths.txt"
  local actual_list="$tmp_dir/actual-paths.txt"
  local path actual_path expected_path count
  local stale=()

  expected_paths | sort > "$expected_list"
  actual_paths "$SKILLS_DIR" | sort > "$actual_list"

  while IFS= read -r path; do
    if ! path_is_expected "$path" "$expected_list"; then
      stale+=("skills/$path")
    fi
  done < "$actual_list"

  while IFS= read -r path; do
    actual_path="$SKILLS_DIR/${path%/}"
    expected_path="$expected_dir/${path%/}"

    if [[ "$path" == */ ]]; then
      [ -d "$actual_path" ] || stale+=("skills/$path")
      continue
    fi

    if [ ! -f "$actual_path" ]; then
      stale+=("skills/$path")
      continue
    fi

    if ! checksums_match "$actual_path" "$expected_path"; then
      stale+=("skills/$path")
    fi
  done < "$expected_list"

  if [ "${#stale[@]}" -ne 0 ]; then
    printf 'build-skills: stale generated skill paths:\n' >&2
    count=0
    for path in "${stale[@]}"; do
      printf '  %s\n' "$path" >&2
      count=$((count + 1))
      if [ "$count" -ge 20 ] && [ "${#stale[@]}" -gt 20 ]; then
        printf '  ... and %s more\n' "$((${#stale[@]} - count))" >&2
        break
      fi
    done
    return 1
  fi
}

validate_sources

if [ "$CHECK_MODE" -eq 1 ]; then
  TMP_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/build-skills.XXXXXX")"
  trap 'rm -rf "$TMP_PARENT"' EXIT
  TMP_SKILLS="$TMP_PARENT/skills"
  generate_all "$TMP_SKILLS"
  compare_generated "$TMP_SKILLS" "$TMP_PARENT"
else
  generate_all "$SKILLS_DIR"
fi
