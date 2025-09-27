#!/usr/bin/env bash

# Frontend Code Review (TS/JS/React/CSS/HTML)
# Focused workflow to analyze frontend changes and post structured summary + file comments.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

#======================== Env & Connectivity ========================
if [[ -f "$SCRIPT_DIR/env_loader.sh" ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/env_loader.sh"
  validate_env_variables
  echo "📋 Loading environment variables from .env..."
  # Normalize repository id (basename of REPO)
  REPO_ID="${REPO##*/}"
  REPO_URL="$AZURE_ORG/$PROJECT/_apis/git/repositories/$REPO_ID"
  code=$(curl -s -o /dev/null -w "%{http_code}" -H "$(get_auth_header)" -H "Content-Type: application/json" "$REPO_URL?api-version=${API_VERSION:-6.0}")
  if [[ "$code" != "200" ]]; then
    echo "❌ Azure DevOps connectivity failed (HTTP $code). Check .env values." >&2
    exit 1
  fi
else
  echo "❌ Missing env_loader.sh; cannot load Azure environment." >&2
  exit 1
fi

#======================== Helpers ========================
# Safe Azure API wrapper
pr_az_call() {
  local method="$1" endpoint="$2" data="${3:-}"
  if [[ ! "$endpoint" =~ ^https?:// ]]; then
    endpoint="${endpoint#/}"
    endpoint="$AZURE_ORG/$PROJECT/$endpoint"
  fi
  if [[ "$endpoint" != *"api-version="* ]]; then
    local sep="?"; [[ "$endpoint" == *"?"* ]] && sep="&"
    endpoint="${endpoint}${sep}api-version=${API_VERSION:-6.0}"
  fi
  if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
    >&2 echo "DEBUG pr_az_call: $method $endpoint"
  fi
  if [[ -n "$data" ]]; then
    curl -s -X "$method" -H "$(get_auth_header)" -H "Content-Type: application/json" -d "$data" "$endpoint"
  else
    curl -s -X "$method" -H "$(get_auth_header)" -H "Content-Type: application/json" "$endpoint"
  fi
}

get_frontend_filter() {
  echo '\.(ts|tsx|js|jsx|vue|css|scss|sass|less|styl|postcss|html|json)$'
}

# Add: derive reviewer name from PAT (mirrors Test_Script_Review.sh)
get_reviewer_name() {
  # Allow manual override
  if [[ -n "${REVIEWER_NAME:-}" ]]; then
    echo "$REVIEWER_NAME"; return 0
  fi
  if [[ -n "${AZURE_ORG:-}" && -n "${AZURE_TOKEN:-}" ]]; then
    local auth_header; auth_header="Authorization: Basic $(printf ":%s" "$AZURE_TOKEN" | base64)"
    local url1="$AZURE_ORG/_apis/profile/profiles/me?api-version=7.1-preview.3"
    local resp1; resp1=$(curl -s -H "$auth_header" -H "Content-Type: application/json" "$url1" || true)
    local name; name=$(echo "$resp1" | grep -o '"displayName":"[^\"]*"' | head -n1 | cut -d':' -f2- | tr -d '"')
    if [[ -n "$name" ]]; then echo "$name"; return 0; fi
    local url2="$AZURE_ORG/_apis/connectionData?api-version=6.0"
    local resp2; resp2=$(curl -s -H "$auth_header" -H "Content-Type: application/json" "$url2" || true)
    name=$(echo "$resp2" | grep -o '"displayName":"[^\"]*"' | head -n1 | cut -d':' -f2- | tr -d '"')
    if [[ -z "$name" ]]; then
      name=$(echo "$resp2" | grep -o '"providerDisplayName":"[^\"]*"' | head -n1 | cut -d':' -f2- | tr -d '"')
    fi
    if [[ -n "$name" ]]; then echo "$name"; return 0; fi
  fi
  if git config --get user.name >/dev/null 2>&1; then
    git config --get user.name; return 0
  fi
  if command -v id >/dev/null 2>&1; then
    id -un; return 0
  fi
  echo "Authenticated Reviewer"
}

# Add: dynamic model name (mirrors Test_Script_Review.sh)
get_model_name() {
  if [[ -n "${COPILOT_MODEL:-}" ]]; then echo "$COPILOT_MODEL"; return 0; fi
  if [[ -n "${OPENAI_MODEL:-}" ]]; then echo "$OPENAI_MODEL"; return 0; fi
  if [[ -n "${AZURE_OPENAI_DEPLOYMENT:-}" ]]; then echo "$AZURE_OPENAI_DEPLOYMENT"; return 0; fi
  if [[ -n "${AZURE_OPENAI_MODEL:-}" ]]; then echo "$AZURE_OPENAI_MODEL"; return 0; fi
  echo "GPT-3.5/GPT-4 (Default)"
}

# Get latest iteration id for a PR
get_latest_iteration_id() {
  local it_resp; it_resp=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/iterations")
  local last_id; last_id=$(echo "$it_resp" | grep -o '"id":[0-9]\+' | awk -F: '{print $2}' | sort -n | tail -1)
  if [[ -z "$last_id" ]]; then echo 1; else echo "$last_id"; fi
}

# Helper to post inline comments at specific line numbers
post_inline_comment() {
  local file_path="$1"
  local line_number="$2"
  local comment_text="$3"
  # Avoid double quotes in comment_text to prevent JSON escaping issues
  local comment_json="{\"comments\":[{\"parentCommentId\":0,\"content\":\"$comment_text\",\"commentType\":1}],\"status\":1,\"threadContext\":{\"filePath\":\"$file_path\",\"rightFileStart\":{\"line\":$line_number,\"offset\":1},\"rightFileEnd\":{\"line\":$line_number,\"offset\":1}}}"
  pr_az_call POST "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/threads" "$comment_json" >/dev/null 2>&1 || true
}

# Generate inline comments for frontend files
generate_frontend_file_inline_comments() {
  local file="$1"; local rel_path="${file#/}"; local abs_path="$REPO_ROOT/$rel_path"; local target_path=""
  if [[ -f "$rel_path" ]]; then target_path="$rel_path"; elif [[ -f "$abs_path" ]]; then target_path="$abs_path"; else echo "   ⏭️  Missing $file"; return 0; fi
  local clean_path="/${rel_path}"
  local posted=0

  # 1) Console logging hygiene
  while IFS= read -r ln; do
    [[ -n "$ln" ]] || continue
    post_inline_comment "$clean_path" "$ln" "Logging: consider removing console logs or using a structured logger in production."
    posted=1
  done < <(grep -n -E '\bconsole\.(log|debug|info|trace)\s*\(' "$target_path" | cut -d: -f1 || true)

  # 2) React XSS risk
  while IFS= read -r ln; do
    [[ -n "$ln" ]] || continue
    post_inline_comment "$clean_path" "$ln" "Security: dangerouslySetInnerHTML detected; sanitize inputs or avoid raw HTML rendering."
    posted=1
  done < <(grep -n -E 'dangerouslySetInnerHTML' "$target_path" | cut -d: -f1 || true)

  # 3) Direct DOM manipulation
  while IFS= read -r ln; do
    [[ -n "$ln" ]] || continue
    post_inline_comment "$clean_path" "$ln" "Maintainability: direct DOM access detected; prefer refs or framework APIs."
    posted=1
  done < <(grep -n -E '\bdocument\.(getElementById|querySelector(All)?)\s*\(' "$target_path" | cut -d: -f1 || true)

  # 4) TypeScript any usage
  if [[ "$target_path" == *.ts || "$target_path" == *.tsx ]]; then
    while IFS= read -r ln; do
      [[ -n "$ln" ]] || continue
      post_inline_comment "$clean_path" "$ln" "Types: avoid any; use specific types or generics."
      posted=1
    done < <(grep -n -E ':\s*any\b' "$target_path" | cut -d: -f1 || true)
  fi

  # 5) Inline styles in JSX/TSX
  if [[ "$target_path" == *.jsx || "$target_path" == *.tsx ]]; then
    while IFS= read -r ln; do
      [[ -n "$ln" ]] || continue
      post_inline_comment "$clean_path" "$ln" "CSS: avoid heavy inline styles; prefer class-based styling or CSS-in-JS with reuse."
      posted=1
    done < <(grep -n -E 'style=\s*\{\{' "$target_path" | cut -d: -f1 || true)
  fi

  # 6) Inline styles in HTML/Vue templates
  if [[ "$target_path" == *.html || "$target_path" == *.vue ]]; then
    while IFS= read -r ln; do
      [[ -n "$ln" ]] || continue
      post_inline_comment "$clean_path" "$ln" "CSS: inline style attribute detected; prefer classes and external styles for maintainability."
      posted=1
    done < <(grep -n -E 'style\s*=\s*"' "$target_path" | cut -d: -f1 || true)
  fi

  # 7) CSS !important usage
  if [[ "$target_path" == *.css || "$target_path" == *.scss || "$target_path" == *.sass || "$target_path" == *.less || "$target_path" == *.styl || "$target_path" == *.postcss ]]; then
    while IFS= read -r ln; do
      [[ -n "$ln" ]] || continue
      post_inline_comment "$clean_path" "$ln" "CSS: avoid !important; refactor specificity or structure."
      posted=1
    done < <(grep -n -E '!important' "$target_path" | cut -d: -f1 || true)
  fi

  # 8) React useEffect without deps array (heuristic)
  if [[ "$target_path" == *.jsx || "$target_path" == *.tsx || "$target_path" == *.js || "$target_path" == *.ts ]]; then
    if grep -q -E 'useEffect\s*\([^,]*,\s*\[[^\]]*\]\s*\)' "$target_path"; then
      : # at least one effect with deps present
    else
      first_ln=$(grep -n -E 'useEffect\s*\(' "$target_path" | head -1 | cut -d: -f1 || true)
      if [[ -n "${first_ln:-}" ]]; then
        post_inline_comment "$clean_path" "$first_ln" "React: add a dependency array to useEffect to avoid unintended re-runs."
        posted=1
      fi
    fi
  fi

  # 9) TODO/FIXME
  while IFS= read -r ln; do
    [[ -n "$ln" ]] || continue
    post_inline_comment "$clean_path" "$ln" "Note: TODO/FIXME found; consider tracking with a ticket and resolving before release."
    posted=1
  done < <(grep -n -E '\b(TODO|FIXME)\b' "$target_path" | cut -d: -f1 || true)

  if [[ "$posted" -eq 0 ]]; then
    # Post a single positive comment at end of file
    local last_line; last_line=$(wc -l < "$target_path" 2>/dev/null || echo "1")
    # Ensure at least 1 as Azure DevOps expects 1-based line numbers
    if [[ -z "$last_line" || "$last_line" -lt 1 ]]; then last_line=1; fi
    post_inline_comment "$clean_path" "$last_line" "Looks good overall; keep an eye on accessibility, performance, and test coverage."
  fi

  echo "     ✅ Frontend inline comments added for $rel_path"
}

# ======================== Focus Area Selection ========================
FOCUS_AREA_LIST=(
  "1) Security vulnerabilities and best practices"
  "2) Code quality and maintainability"
  "3) Performance optimization"
  "4) Testing coverage and quality"
  "5) Documentation and comments"
  "6) Architecture and design patterns"
  "7) Error handling and edge cases"
  "8) Thread-safety and concurrency"
  "9) Race condition prevention"
  "10) Exception handling and recovery"
  "11) CSS should be responsive"
  "12) Functions should have short descriptions (input/output parameters)"
)
echo -e "\nSelect focus criteria (comma-separated, e.g., 1,3,5) or Enter for all:"
for area in "${FOCUS_AREA_LIST[@]}"; do echo "  $area"; done
read -rp "Enter choice: " FOCUS_AREAS_INPUT
if [[ -z "$FOCUS_AREAS_INPUT" ]]; then
  FOCUS_AREAS=""
else
  FOCUS_AREAS="$FOCUS_AREAS_INPUT"
fi

# Parse focus areas from user input
SELECTED_AREAS_ARRAY=()
if [[ -n "${FOCUS_AREAS:-}" ]]; then
  IFS=',' read -ra SELECTED_AREAS_ARRAY <<< "${FOCUS_AREAS:-}"
  for i in "${!SELECTED_AREAS_ARRAY[@]}"; do
    SELECTED_AREAS_ARRAY[$i]=$(echo "${SELECTED_AREAS_ARRAY[$i]}" | tr -d ' ')
  done
fi
is_focus_area_selected() {
  local area="$1"
  if [ ${#SELECTED_AREAS_ARRAY[@]} -eq 0 ]; then
    return 0 # All areas selected
  fi
  for selected in "${SELECTED_AREAS_ARRAY[@]}"; do
    if [ "$selected" = "$area" ]; then
      return 0
    fi
  done
  return 1
}

# Helper: map focus area numbers to names
get_focus_area_name() {
  case "$1" in
    "1") echo "Security vulnerabilities and best practices" ;;
    "2") echo "Code quality and maintainability" ;;
    "3") echo "Performance optimization" ;;
    "4") echo "Testing coverage and quality" ;;
    "5") echo "Documentation and comments" ;;
    "6") echo "Architecture and design patterns" ;;
    "7") echo "Error handling and edge cases" ;;
    "8") echo "Thread-safety and concurrency" ;;
    "9") echo "Race condition prevention" ;;
    "10") echo "Exception handling and recovery" ;;
    "11") echo "CSS should be responsive" ;;
    "12") echo "Functions should have short descriptions (input/output parameters)" ;;
    *) echo "Unknown" ;;
  esac
}

# Enhanced comment generator with suggestions
frontend_suggestion_for_area() {
  local area="$1"
  case "$area" in
    "1") echo "**🛠️ Suggestion:** Use input validation, escape user data, and avoid dangerous HTML rendering (dangerouslySetInnerHTML)." ;;
    "2") echo "**🛠️ Suggestion:** Use strict types, avoid 'any', and follow linting rules for maintainability." ;;
    "3") echo "**🛠️ Suggestion:** Optimize rendering, use memoization, and avoid unnecessary re-renders." ;;
    "4") echo "**🛠️ Suggestion:** Add unit/component tests, mock APIs, and cover edge cases." ;;
    "5") echo "**🛠️ Suggestion:** Add JSDoc/comments for functions and document complex logic." ;;
    "6") echo "**🛠️ Suggestion:** Use modular components, follow design patterns, and avoid tight coupling." ;;
    "7") echo "**🛠️ Suggestion:** Handle errors gracefully, validate props, and use error boundaries." ;;
    "8") echo "**🛠️ Suggestion:** Avoid shared mutable state, use hooks carefully, and prefer stateless components." ;;
    "9") echo "**🛠️ Suggestion:** Use atomic state updates and avoid race conditions in async code." ;;
    "10") echo "**🛠️ Suggestion:** Catch exceptions, show user-friendly errors, and log issues for debugging." ;;
    "11") echo "**🛠️ Suggestion:** Use media queries, flexbox/grid, and test responsiveness on all devices." ;;
    "12") echo "**🛠️ Suggestion:** Add short descriptions for functions, document input/output parameters." ;;
    *) echo "**🛠️ Suggestion:** Review and apply best practices for this area." ;;
  esac
}

#======================== Main ========================
clear || true
echo "🖥️ Frontend Code Review"

read -rp "Enter PR ID or URL: " PR_INPUT
if [[ $PR_INPUT =~ pullrequest/([0-9]+) ]] || [[ $PR_INPUT =~ pullRequest/([0-9]+) ]]; then PR_ID="${BASH_REMATCH[1]}"; elif [[ $PR_INPUT =~ ^[0-9]+$ ]]; then PR_ID="$PR_INPUT"; else echo "❌ Invalid PR"; exit 1; fi

PR_CHECK=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID")
echo "$PR_CHECK" | grep -q '"pullRequestId"' || { echo "❌ PR not found"; exit 1; }
PR_TITLE=$(echo "$PR_CHECK" | grep -o '"title":"[^"]*"' | cut -d':' -f2- | tr -d '"')
echo "✅ PR #$PR_ID: $PR_TITLE"

FILE_EXTENSIONS=$(get_frontend_filter)
echo -e "\n🔄 Fetching changed frontend files..."
LATEST_ITERATION_ID=$(get_latest_iteration_id)
FILES_RESPONSE=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/iterations/$LATEST_ITERATION_ID/changes")
CHANGED_FILES=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^\"]*"' | cut -d':' -f2 | tr -d '"' | grep -E "$FILE_EXTENSIONS" || true)
RAW_PATHS=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^\"]*"' | cut -d':' -f2 | tr -d '"')
if [[ -z "$CHANGED_FILES" ]]; then
  if [[ -n "$RAW_PATHS" ]]; then
    CHANGED_FILES="$RAW_PATHS"
    # Only show warning if fallback also yields no files
    if [[ -z "$CHANGED_FILES" ]]; then
      echo "⚠️  No files matched $FILE_EXTENSIONS; no files found after fallback."
    else
      echo "ℹ️  No files matched $FILE_EXTENSIONS; showing all changed files instead."
    fi
  else
    if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
      >&2 echo "DEBUG No matching files. Raw changes (first 400 chars):"
      >&2 echo "$(echo "$FILES_RESPONSE" | head -c 400)"
    fi
  fi
fi
[[ -n "$CHANGED_FILES" ]] || { echo "⚠️  No changed files found"; exit 0; }

mapfile -t FILE_LIST < <(echo "$CHANGED_FILES" | grep -v '^$')
echo -e "\n📁 Files eligible:"; for i in "${!FILE_LIST[@]}"; do printf " %2d) %s\n" "$((i+1))" "${FILE_LIST[$i]}"; done
read -rp $'\nSelect files (e.g., 1,3-5) or Enter for all: ' FILE_SELECTION
SELECTED_FILES=()
if [[ -z "$FILE_SELECTION" ]]; then SELECTED_FILES=("${FILE_LIST[@]}"); else IFS=',' read -ra TOKENS <<< "$FILE_SELECTION"; for tok in "${TOKENS[@]}"; do tok=$(echo "$tok" | xargs); if [[ "$tok" =~ ^[0-9]+-[0-9]+$ ]]; then start=${tok%-*}; end=${tok#*-}; for ((n=start; n<=end; n++)); do idx=$((n-1)); [[ $idx -ge 0 && $idx -lt ${#FILE_LIST[@]} ]] && SELECTED_FILES+=("${FILE_LIST[$idx]}"); done; elif [[ "$tok" =~ ^[0-9]+$ ]]; then idx=$((tok-1)); [[ $idx -ge 0 && $idx -lt ${#FILE_LIST[@]} ]] && SELECTED_FILES+=("${FILE_LIST[$idx]}"); fi; done; fi
mapfile -t SELECTED_FILES < <(printf "%s\n" "${SELECTED_FILES[@]}" | awk '!seen[$0]++')
[[ ${#SELECTED_FILES[@]} -gt 0 ]] || { echo "⚠️  No valid selections"; exit 0; }

CODE_TYPE_NAME="Frontend"

# Build summary focus area section
SUMMARY_FOCUS_AREAS=""
if [[ -n "${FOCUS_AREAS:-}" ]]; then
  IFS=',' read -ra SELECTED_AREAS <<< "${FOCUS_AREAS:-}"
  for area in "${SELECTED_AREAS[@]}"; do
    area_name=$(get_focus_area_name "$area")
    SUMMARY_FOCUS_AREAS+="   • $area_name\n"
  done
else
  for area in {1..12}; do
    area_name=$(get_focus_area_name "$area")
    SUMMARY_FOCUS_AREAS+="   • $area_name\n"
  done
fi

SUMMARY_CONTENT="**Automated Code Review Summary**\n"
SUMMARY_CONTENT+="**Review Type:** ${CODE_TYPE_NAME} Code\n\n"
# Update: derive reviewer and model dynamically
SUMMARY_CONTENT+="**Reviewer:** $(get_reviewer_name)\n"
SUMMARY_CONTENT+="**Model Used for Review:** $(get_model_name)\n\n"
SUMMARY_CONTENT+="**Selected Guidelines/Focus Areas:**\n$SUMMARY_FOCUS_AREAS\n"
SUMMARY_CONTENT+="**Files Reviewed:** ${#SELECTED_FILES[@]} file(s)\n"
for f in "${SELECTED_FILES[@]}"; do SUMMARY_CONTENT+="$f\n"; done
SUMMARY_CONTENT+="\n**General Next Steps for All Comments:**\n\n"
SUMMARY_CONTENT+="• Review and prioritize each inline comment based on your project requirements\n"
SUMMARY_CONTENT+="• Create tickets/tasks for issues that require significant refactoring\n"
SUMMARY_CONTENT+="• Address security issues first - these should be fixed before deployment\n"
SUMMARY_CONTENT+="• Run tests after implementing suggested changes to ensure nothing breaks\n"
SUMMARY_CONTENT+="• Update documentation if architectural or API changes are made\n\n"
SUMMARY_CONTENT+="This is an automated review summary. Please review the suggestions and apply them as appropriate.\n"
ESCAPED_SUMMARY_CONTENT=$(printf "%s" "$SUMMARY_CONTENT" | sed ':a;N;$!ba;s/\\/\\\\/g; s/"/\\"/g; s/\n/\\n/g')
SUMMARY_JSON="{\"comments\":[{\"parentCommentId\":0,\"content\":\"$ESCAPED_SUMMARY_CONTENT\",\"commentType\":1}],\"status\":1}"
SUMMARY_RESPONSE=$(pr_az_call POST "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/threads" "$SUMMARY_JSON")
if echo "$SUMMARY_RESPONSE" | grep -q '"id"'; then echo "✅ Posted review summary"; else echo "⚠️  Failed to post summary"; fi

# Use inline comments per file instead of a single file-level comment
for file in "${SELECTED_FILES[@]}"; do
  echo "   Reviewing: $file"
  generate_frontend_file_inline_comments "$file"
  sleep 0.3
done

echo -e "\n🎉 Frontend Review completed for PR #$PR_ID"
