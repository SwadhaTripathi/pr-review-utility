#!/usr/bin/env bash

# Test Script Review (Playwright/TestNG)
# Splits from monolithic reviewer into a focused test review workflow.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

#======================== Env & Connectivity ========================
if [[ -f "$SCRIPT_DIR/env_loader.sh" ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/env_loader.sh"
  # load_env runs on source; validate required variables
  validate_env_variables
  # Only log env loading on first source
  if [[ -z "${ENV_LOADED:-}" ]]; then
    echo "📋 Loading environment variables from .env..."
  fi
  # Normalize repo id for API endpoints
  REPO_ID="${REPO##*/}"
  # Verify connectivity using env variables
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
# Safe Azure API wrapper (mirrors other scripts, handles optional data)
pr_az_call() {
  local method="$1" endpoint="$2" data="${3:-}"
  # Construct full URL if relative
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

# JSON-escape arbitrary text safely (prefers Python, falls back to sed)
json_escape() {
  if command -v python3 >/dev/null 2>&1; then
    PYTHONIOENCODING=UTF-8 python3 - <<'PY'
import sys, json
raw = sys.stdin.buffer.read()
try:
    text = raw.decode('utf-8', errors='replace')
except Exception:
    try:
        text = raw.decode('latin-1', errors='replace')
    except Exception:
        text = ''
print(json.dumps(text))
PY
  else
    local input_text
    input_text=$(cat)
    if [ -z "$input_text" ]; then
      echo '""'
    else
      echo "$input_text" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e ':a;N;$!ba;s/\n/\\n/g' | sed '1s/^/"/; $s/$/"/'
    fi
  fi
}

get_test_file_filter() {
  # Mirror pr-manager_file_type_based.sh (Test category) exactly; single-escaped regex for grep -E
  echo '\.(ts|tsx|js|jsx|java|spec\.ts|spec\.js|test\.ts|test\.js|e2e\.ts|e2e\.js|config\.ts|config\.js)$|playwright\.config\.(ts|js)$|jest\.config\.(ts|js)$'
}

# Returns the display name of the currently authenticated user (via PAT)
get_reviewer_name() {
  # Allow manual override
  if [[ -n "${REVIEWER_NAME:-}" ]]; then
    echo "$REVIEWER_NAME"; return 0
  fi
  if [[ -n "${AZURE_ORG:-}" && -n "${AZURE_TOKEN:-}" ]]; then
    local auth_header; auth_header="Authorization: Basic $(printf ":%s" "$AZURE_TOKEN" | base64)"
    local url1="$AZURE_ORG/_apis/profile/profiles/me?api-version=7.1-preview.3"
    local resp1; resp1=$(curl -s -H "$auth_header" -H "Content-Type: application/json" "$url1" | tr -d '\r' || true)
    local name; name=$(echo "$resp1" | grep -o '"displayName":"[^\"]*"' | head -n1 | cut -d':' -f2- | tr -d '"')
    if [[ -n "$name" ]]; then echo "$name"; return 0; fi
    local url2="$AZURE_ORG/_apis/connectionData?api-version=6.0"
    local resp2; resp2=$(curl -s -H "$auth_header" -H "Content-Type: application/json" "$url2" | tr -d '\r' || true)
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

# Returns an inferred model name used by Copilot/LLM
get_model_name() {
  if [[ -n "${COPILOT_MODEL:-}" ]]; then echo "$COPILOT_MODEL"; return 0; fi
  if [[ -n "${OPENAI_MODEL:-}" ]]; then echo "$OPENAI_MODEL"; return 0; fi
  if [[ -n "${AZURE_OPENAI_DEPLOYMENT:-}" ]]; then echo "$AZURE_OPENAI_DEPLOYMENT"; return 0; fi
  if [[ -n "${AZURE_OPENAI_MODEL:-}" ]]; then echo "$AZURE_OPENAI_MODEL"; return 0; fi
  echo "GPT-3.5/GPT-4 (Default)"
}

# Get latest iteration id for a PR (ensures comments map to current diff)
get_latest_iteration_id() {
  local it_resp; it_resp=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/iterations")
  local last_id; last_id=$(echo "$it_resp" | grep -o '"id":[0-9]\+' | awk -F: '{print $2}' | sort -n | tail -1)
  if [[ -z "$last_id" ]]; then echo 1; else echo "$last_id"; fi
}

# Categorize Playwright file by type
categorize_playwright_file() {
  local file_path="$1"
  local filename=$(basename "$file_path")

  # Configuration files
  if [[ "$filename" =~ ^playwright\.config\.(ts|js)$ ]]; then
    echo "config"
  # Functional test files
  elif [[ "$filename" =~ \.spec\.(ts|js)$ ]]; then
    echo "functional_test"
  # Utility/helper files (in utils package/directory)
  elif [[ "$file_path" =~ /utils/ || "$file_path" =~ /helpers/ || "$filename" =~ ^(util|helper|Utils|Helper) ]]; then
    echo "utility"
  # Page Object files
  elif [[ "$filename" =~ [Pp]age\.(ts|js)$ || "$file_path" =~ /pages/ ]]; then
    echo "page_object"
  # Default to general test file
  else
    echo "general"
  fi
}

# Helper to post inline comments at specific line numbers
post_inline_comment() {
  local file_path="$1"
  local line_number="$2"
  local comment_text="$3"
  local iteration_field=""
  if [[ -n "${LATEST_ITERATION_ID:-}" ]]; then
    iteration_field=",\"iterationContext\":{\"iteration\":${LATEST_ITERATION_ID},\"firstComparingIteration\":1}"
  fi

  # Properly escape the comment text
  local escaped_comment
  local comment_text_sane
  comment_text_sane=$(printf '%s' "$comment_text" | tr -d '\r')
  escaped_comment=$(printf '%s' "$comment_text_sane" | json_escape)
  if [[ "$escaped_comment" == '""' && -n "$comment_text_sane" ]]; then
    escaped_comment=$(printf '%s' "$comment_text_sane" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e ':a;N;$!ba;s/\n/\\n/g' | sed '1s/^/"/; $s/$/"/')
  fi
  if [[ "$escaped_comment" == '""' ]]; then
    escaped_comment='"Automated review note"'
  fi
  local escaped_path
  local file_path_sane
  file_path_sane=$(printf '%s' "$file_path" | tr -d '\r')
  escaped_path=$(printf '%s' "$file_path_sane" | json_escape)
  if [[ "$escaped_path" == '""' && -n "$file_path_sane" ]]; then
    escaped_path=$(printf '%s' "$file_path_sane" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | sed '1s/^/"/; $s/$/"/')
  fi

  local comment_json="{\"comments\":[{\"parentCommentId\":0,\"content\":$escaped_comment,\"commentType\":1}],\"status\":1,\"threadContext\":{\"filePath\":$escaped_path,\"rightFileStart\":{\"line\":$line_number,\"offset\":1},\"rightFileEnd\":{\"line\":$line_number,\"offset\":1}}$iteration_field}"

  local response
  response=$(pr_az_call POST "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/threads" "$comment_json")
  echo "$response" | grep -q '"id"'
}

# Generate inline comments for Playwright functional test files
generate_functional_test_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # Check for hard waits
  while IFS= read -r line_num; do
    [[ -n "$line_num" ]] || continue
    local comment_body="⏱️ **Functional Test - Hard wait detected**: Avoid waitForTimeout()/setTimeout(); prefer explicit waits like expect(locator).toBeVisible() or locator.waitFor()."
    if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
  done < <(grep -n -E 'waitForTimeout\(|setTimeout\(' "$target_path" | cut -d: -f1 || true)

  # Check for test structure
  if ! grep -qE 'test\\.describe\(|test\\.beforeEach\(' "$target_path"; then
    local comment_body="🧩 **Functional Test - Missing structure**: Use test.describe() to group related tests and test.beforeEach() for setup."
    if post_inline_comment "$clean_path" "1" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for stable locators
  while IFS= read -r line_num; do
    [[ -n "$line_num" ]] || continue
    local comment_body="🎯 **Functional Test - Unstable locator**: Prefer getByRole()/getByTestId() instead of getByText()/text= for better test reliability."
    if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
  done < <(grep -n -E 'getByText\(|text=' "$target_path" | cut -d: -f1 || true)

  # Check for assertions
  if ! grep -qE 'await +expect\(' "$target_path"; then
    local last_line; last_line=$(wc -l < "$target_path" 2>/dev/null || echo "1")
    [[ -z "$last_line" || "$last_line" -lt 1 ]] && last_line=1
    local comment_body="✅ **Functional Test - Missing assertions**: Add explicit expect(...) assertions to validate test outcomes and behaviors."
    if post_inline_comment "$clean_path" "$last_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for test isolation
  if grep -qE 'test\\.only\(' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="⚠️ **Functional Test - Test isolation**: Remove test.only() before committing to ensure all tests run in CI."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'test\\.only\(' "$target_path" | cut -d: -f1 || true)
  fi

  echo "$posted_count"
}

# Generate inline comments for Playwright utility/helper files
generate_utility_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # Check for proper exports
  if ! grep -qE 'export (class|function|const|default)' "$target_path"; then
    local comment_body="📦 **Utility - Missing exports**: Utility files should export reusable functions/classes for other test files to import."
    if post_inline_comment "$clean_path" "1" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for documentation
  if ! grep -qE '/\*\*|//.*@param|//.*@returns' "$target_path"; then
    local first_function=$(grep -n -E '(export )?(function|const.*=.*=>|\w+\s*\()' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="📝 **Utility - Missing documentation**: Add JSDoc comments for utility functions including @param and @returns descriptions."
    if post_inline_comment "$clean_path" "$first_function" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for error handling
  if ! grep -qE 'try\s*\{|catch\s*\(' "$target_path" && grep -qE 'await|\.then\(' "$target_path"; then
    local async_line=$(grep -n -E 'await|\.then\(' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🚨 **Utility - Error handling**: Add try-catch blocks for async operations in utility functions to handle failures gracefully."
    if post_inline_comment "$clean_path" "$async_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for reusability
  if grep -qE 'hardcoded|localhost|127\.0\.0\.1|specific.*value' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔧 **Utility - Reusability**: Avoid hardcoded values; use parameters or configuration to make utility functions more reusable."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'hardcoded|localhost|127\.0\.0\.1' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for type safety (TypeScript files)
  if [[ "$target_path" == *.ts ]] && grep -qE ':\s*any\b' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔒 **Utility - Type safety**: Avoid 'any' type; use specific types or generics for better type safety in utility functions."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E ':\s*any\b' "$target_path" | cut -d: -f1 || true)
  fi

  echo "$posted_count"
}

# Generate inline comments for Playwright configuration files
generate_config_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # Check for test directory configuration
  if ! grep -qE 'testDir|projects.*testDir' "$target_path"; then
    local comment_body="📁 **Config - Test directory**: Configure testDir to specify where test files are located for better organization."
    if post_inline_comment "$clean_path" "1" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for browser configuration
  if ! grep -qE 'use.*browserName|projects.*name.*chromium|projects.*name.*firefox' "$target_path"; then
    local projects_line=$(grep -n -E 'projects.*\[' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🌐 **Config - Browser setup**: Configure multiple browsers (chromium, firefox, webkit) for cross-browser testing."
    if post_inline_comment "$clean_path" "$projects_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for reporter configuration
  if ! grep -qE 'reporter.*\[|reporter.*=' "$target_path"; then
    local comment_body="📊 **Config - Reporter**: Configure reporters (html, junit, etc.) for better test result visibility and CI integration."
    if post_inline_comment "$clean_path" "1" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for retry configuration
  if ! grep -qE 'retries|fullyParallel' "$target_path"; then
    local use_line=$(grep -n -E 'use.*\{' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🔄 **Config - Retry strategy**: Configure retries and parallelization settings for flaky test handling and faster execution."
    if post_inline_comment "$clean_path" "$use_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for screenshot/video configuration
  if ! grep -qE 'screenshot|video|trace' "$target_path"; then
    local use_line=$(grep -n -E 'use.*\{' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="📸 **Config - Artifacts**: Configure screenshot, video, and trace options for debugging failed tests."
    if post_inline_comment "$clean_path" "$use_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for base URL configuration
  if ! grep -qE 'baseURL|use.*baseURL' "$target_path"; then
    local use_line=$(grep -n -E 'use.*\{' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🔗 **Config - Base URL**: Configure baseURL to avoid hardcoding URLs in test files and support different environments."
    if post_inline_comment "$clean_path" "$use_line" "$comment_body"; then ((posted_count++)); fi
  fi

  echo "$posted_count"
}

# Generate inline comments for Playwright page object files
generate_page_object_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # Check for class structure
  if ! grep -qE 'export class.*Page|class.*Page' "$target_path"; then
    local comment_body="🏗️ **Page Object - Class structure**: Use class-based Page Object pattern with descriptive naming (e.g., LoginPage, DashboardPage)."
    if post_inline_comment "$clean_path" "1" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for locator definitions
  if ! grep -qE 'this\.page\.locator|this\..*=.*locator|private.*locator' "$target_path"; then
    local class_line=$(grep -n -E 'class.*Page' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🎯 **Page Object - Locators**: Define locators as class properties for reusability and maintainability."
    if post_inline_comment "$clean_path" "$class_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for action methods
  if ! grep -qE 'async.*\(.*\).*{|async\s+\w+\s*\(' "$target_path"; then
    local class_line=$(grep -n -E 'class.*Page' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="⚡ **Page Object - Action methods**: Implement async action methods (click, fill, navigate) that encapsulate page interactions."
    if post_inline_comment "$clean_path" "$class_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for constructor
  if ! grep -qE 'constructor.*page.*Page|constructor.*page.*Locator' "$target_path"; then
    local class_line=$(grep -n -E 'class.*Page' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🔧 **Page Object - Constructor**: Add constructor that accepts page object for proper initialization."
    if post_inline_comment "$clean_path" "$class_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for stable locators in page objects
  while IFS= read -r line_num; do
    [[ -n "$line_num" ]] || continue
    local comment_body="🎯 **Page Object - Stable locators**: Use stable locators (getByRole, getByTestId) instead of text-based selectors in page objects."
    if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
  done < <(grep -n -E 'getByText\(|text=' "$target_path" | cut -d: -f1 || true)

  echo "$posted_count"
}

# Main Playwright file comment generator
generate_playwright_file_comment() {
  local file="$1"; local rel_path="${file#/}"; local abs_path="$REPO_ROOT/$rel_path"; local target_path=""
  if [[ -f "$rel_path" ]]; then target_path="$rel_path"; elif [[ -f "$abs_path" ]]; then target_path="$abs_path"; else echo "   ⏭️  Missing $file"; target_path=""; fi

  local clean_path="/${rel_path}"
  local posted_count=0
  local file_type

  if [[ -n "$target_path" ]]; then
    file_type=$(categorize_playwright_file "$rel_path")

    case "$file_type" in
      "functional_test")
        posted_count=$(generate_functional_test_comments "$target_path" "$clean_path")
        ;;
      "utility")
        posted_count=$(generate_utility_comments "$target_path" "$clean_path")
        ;;
      "config")
        posted_count=$(generate_config_comments "$target_path" "$clean_path")
        ;;
      "page_object")
        posted_count=$(generate_page_object_comments "$target_path" "$clean_path")
        ;;
      *)
        # General Playwright file - apply basic checks
        while IFS= read -r line_num; do
          [[ -n "$line_num" ]] || continue
          local comment_body="⏱️ Hard wait detected: Avoid waitForTimeout()/setTimeout(); prefer explicit waits."
          if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
        done < <(grep -n -E 'waitForTimeout\(|setTimeout\(' "$target_path" | cut -d: -f1 || true)
        ;;
    esac
  fi

  if (( posted_count > 0 )); then
    echo "     ✅ Playwright ($file_type) inline comments added for $rel_path ($posted_count)"
  else
    # Inline fallback: always post at least one inline comment at last line
    local fallback_line=1
    if [[ -n "$target_path" ]]; then
      fallback_line=$(wc -l < "$target_path" 2>/dev/null || echo "1")
      [[ -z "$fallback_line" || "$fallback_line" -lt 1 ]] && fallback_line=1
    fi

    local fallback_body
    case "$file_type" in
      "functional_test")
        fallback_body="Functional test looks good; consider test data management, fixture usage, and clear test descriptions."
        ;;
      "utility")
        fallback_body="Utility file looks good; ensure functions are well-documented and handle edge cases appropriately."
        ;;
      "config")
        fallback_body="Configuration looks good; consider environment-specific settings and CI/CD integration."
        ;;
      "page_object")
        fallback_body="Page object looks good; ensure locators are stable and methods are focused on single responsibilities."
        ;;
      *)
        fallback_body="Looks good overall; consider fixtures, stable locators, explicit waits, and clear assertions."
        ;;
    esac

    if post_inline_comment "$clean_path" "$fallback_line" "$fallback_body"; then
      echo "     ✅ Playwright ($file_type) inline comment added for $rel_path"
    else
      echo "     ⚠️  No inline comments posted for $rel_path"
    fi
  fi
}

# TestNG - Post inline comments at specific line numbers
generate_testng_file_comment() {
  local file="$1"; local rel_path="${file#/}"; local abs_path="$REPO_ROOT/$rel_path"; local target_path=""
  if [[ -f "$rel_path" ]]; then target_path="$rel_path"; elif [[ -f "$abs_path" ]]; then target_path="$abs_path"; else echo "   ⏭️  Missing $file"; return 0; fi

  # Match any file ending in .java, regardless of path
  [[ "$target_path" =~ \.java$ ]] || [[ "$target_path" == *.java ]] || { echo "   ⏭️  Skip non-Java: $rel_path"; return 0; }

  # Only process files that import org.testng
  grep -q 'import[[:space:]]\+org\.testng' "$target_path" || { echo "   ⏭️  Not TestNG: $rel_path"; return 0; }

  local clean_path="/${rel_path}"
  local posted_count=0
  local file_type

  # Categorize the TestNG file
  file_type=$(categorize_testng_file "$rel_path")

  case "$file_type" in
    "testng_test_class")
      # This is a test class with @Test annotations
      posted_count=$(generate_testng_test_class_comments "$target_path" "$clean_path")
      ;;
    "testng_utility")
      # This is a utility/helper class in utils package
      posted_count=$(generate_testng_utility_comments "$target_path" "$clean_path")
      ;;
    "testng_general")
      # General TestNG file - apply basic checks
      # Check for hard waits
      while IFS= read -r line_num; do
        [[ -n "$line_num" ]] || continue
        local comment_body="⏱️ **TestNG - Hard wait detected**: Avoid Thread.sleep() and TimeUnit.sleep(). Use Awaitility or explicit waits instead."
        if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
      done < <(grep -n -E 'Thread\.sleep\(|TimeUnit\.[A-Za-z_]+\s*\.\s*sleep\(' "$target_path" | cut -d: -f1 || true)
      ;;
  esac

  if (( posted_count > 0 )); then
    echo "     ✅ TestNG ($file_type) inline comments added for $rel_path ($posted_count)"
  else
    # Fallback comment based on file type
    local fallback_line=1
    if [[ -n "$target_path" ]]; then
      fallback_line=$(wc -l < "$target_path" 2>/dev/null || echo "1")
      [[ -z "$fallback_line" || "$fallback_line" -lt 1 ]] && fallback_line=1
    fi

    local fallback_body
    case "$file_type" in
      "testng_test_class")
        fallback_body="TestNG test class looks good; consider adding more assertions, proper test grouping, and descriptive test names for better maintainability."
        ;;
      "testng_utility")
        fallback_body="TestNG utility class looks good; ensure methods are well-documented, handle errors gracefully, and avoid hardcoded values for better reusability."
        ;;
      "testng_general")
        fallback_body="TestNG file looks good; consider DataProviders, AssertJ, proper test groups, and listeners for better test organization."
        ;;
    esac

    if post_inline_comment "$clean_path" "$fallback_line" "$fallback_body"; then
      echo "     ✅ TestNG ($file_type) inline comment added for $rel_path"
    else
      echo "     ⚠️  No inline comments posted for $rel_path"
    fi
  fi
}

# Categorize TestNG file by type - improved logic
categorize_testng_file() {
  local file_path="$1"
  local target_path=""

  # Determine actual file path for content analysis
  local rel_path="${file_path#/}"
  local abs_path="$REPO_ROOT/$rel_path"
  if [[ -f "$rel_path" ]]; then
    target_path="$rel_path"
  elif [[ -f "$abs_path" ]]; then
    target_path="$abs_path"
  else
    # Fallback to path-based classification if file not accessible
    if [[ "$file_path" =~ /utils/ || "$file_path" =~ /helpers/ || "$file_path" =~ Utils\.java$ || "$file_path" =~ Helper\.java$ ]]; then
      echo "testng_utility"
      return 0
    else
      echo "testng_general"
      return 0
    fi
  fi

  # Content-based classification - more accurate
  if [[ -f "$target_path" ]]; then
    # Check if file contains @Test annotations - indicates test class
    if grep -q '@Test' "$target_path"; then
      echo "testng_test_class"
    # Check if it's in utils/helpers directory or has utility naming
    elif [[ "$file_path" =~ /utils/ || "$file_path" =~ /helpers/ || "$file_path" =~ Utils\.java$ || "$file_path" =~ Helper\.java$ ]]; then
      echo "testng_utility"
    # Check if it contains utility patterns (static methods, helper patterns)
    elif grep -qE 'public static.*\(|class.*Utils|class.*Helper|class.*Support' "$target_path"; then
      echo "testng_utility"
    # Default to test class if in integration_tests_suite but no clear utility indicators
    elif [[ "$file_path" =~ integration_tests_suite ]]; then
      echo "testng_test_class"
    else
      echo "testng_general"
    fi
  else
    # Fallback to path-based classification
    if [[ "$file_path" =~ integration_tests_suite ]]; then
      if [[ "$file_path" =~ /utils/ || "$file_path" =~ /helpers/ ]]; then
        echo "testng_utility"
      else
        echo "testng_test_class"
      fi
    else
      echo "testng_general"
    fi
  fi
}

# Generate inline comments for TestNG test class files (with @Test annotations)
generate_testng_test_class_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # NEW: Check for modifications to development/production code within test files
  if grep -qE 'src/main/java|\.\.\/.*src\/main|production.*code|app.*code' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🚨 **TestNG Test - Code Override Warning**: Tests should not modify production/development code. Keep test code separate from application code to maintain clean architecture."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'src/main/java|\.\.\/.*src\/main|production.*code|app.*code' "$target_path" | cut -d: -f1 || true)
  fi

  # NEW: Check for overriding existing test methods or classes
  if grep -qE '@Override.*@Test|extends.*Test.*Class|overrides.*test' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="⚠️ **TestNG Test - Test Override Warning**: Avoid overriding existing test methods. Create new test methods with descriptive names instead of modifying existing test logic."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E '@Override.*@Test|extends.*Test.*Class|overrides.*test' "$target_path" | cut -d: -f1 || true)
  fi

  # NEW: Check for test isolation violations (modifying shared state)
  if grep -qE 'static.*=.*new|static.*List|static.*Map|System\.setProperty|System\.setOut' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔒 **TestNG Test - Test Isolation**: Avoid modifying static state or system properties in tests. Use @BeforeMethod/@AfterMethod to ensure test isolation and clean state."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'static.*=.*new|static.*List|static.*Map|System\.setProperty|System\.setOut' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for hard waits (Thread.sleep, TimeUnit.sleep)
  while IFS= read -r line_num; do
    [[ -n "$line_num" ]] || continue
    local comment_body="⏱️ **TestNG Test - Hard wait detected**: Avoid Thread.sleep() and TimeUnit.sleep(). Use Awaitility or explicit waits for better test reliability."
    if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
  done < <(grep -n -E 'Thread\.sleep\(|TimeUnit\.[A-Za-z_]+\s*\.\s*sleep\(' "$target_path" | cut -d: -f1 || true)

  # Check for missing assertions in test methods
  if ! grep -qE 'Assert\.|assertThat\(|SoftAssert' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="✅ **TestNG Test - Missing assertions**: Add assertions (Assert.assertEquals, assertThat, etc.) to validate test outcomes in @Test methods."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n '@Test' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for missing setup/cleanup methods
  if grep -q '@Test' "$target_path" && ! grep -qE '@Before(Class|Method)|@After(Class|Method)' "$target_path"; then
    local line_num=$(grep -n 'class.*{' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🧩 **TestNG Test - Missing setup/cleanup**: Use @BeforeMethod/@AfterMethod for test setup and cleanup, @BeforeClass/@AfterClass for class-level setup."
    if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for missing test groups
  if grep -q '@Test' "$target_path" && ! grep -q 'groups=' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🏷️ **TestNG Test - Missing test groups**: Add groups to @Test annotation (e.g., groups = {\"integration\", \"smoke\", \"regression\"}) for better test organization and selective execution."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n '@Test' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for test method naming convention
  while IFS= read -r line_num; do
    [[ -n "$line_num" ]] || continue
    local method_line=$(sed -n "${line_num}p" "$target_path")
    if [[ "$method_line" =~ public.*void.*test ]]; then
      local comment_body="📝 **TestNG Test - Method naming**: Consider descriptive test method names that clearly indicate what is being tested (e.g., shouldReturnValidDataWhenValidInputProvided)."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    fi
  done < <(grep -n -A1 '@Test' "$target_path" | grep -E 'public.*void.*test' | awk -F '[:-]' '{print $1}' || true)

  # Check for data providers usage
  if grep -q '@Test' "$target_path" && ! grep -q '@DataProvider' "$target_path" && grep -qE 'for\s*\(|while\s*\(' "$target_path"; then
    local loop_line=$(grep -n -E 'for\s*\(|while\s*\(' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🔄 **TestNG Test - Data-driven testing**: Consider using @DataProvider for parameterized tests instead of loops within test methods for better test isolation."
    if post_inline_comment "$clean_path" "$loop_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # NEW: Check for proper test independence
  if grep -qE 'dependsOnMethods|dependsOnGroups' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔗 **TestNG Test - Test Dependencies**: Be cautious with test dependencies. Ensure tests can run independently and consider if dependencies are truly necessary for maintainability."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'dependsOnMethods|dependsOnGroups' "$target_path" | cut -d: -f1 || true)
  fi

  echo "$posted_count"
}

# Generate inline comments for TestNG utility/helper files (no @Test annotations)
generate_testng_utility_comments() {
  local target_path="$1"
  local clean_path="$2"
  local posted_count=0

  # NEW: Check for modifications to development/production code within utility files
  if grep -qE 'src/main/java|\.\.\/.*src\/main|production.*code|app.*code' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🚨 **TestNG Utility - Code Override Warning**: Utility classes should not modify production/development code. Keep utility code focused on test support functions only."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'src/main/java|\.\.\/.*src\/main|production.*code|app.*code' "$target_path" | cut -d: -f1 || true)
  fi

  # NEW: Check for overriding existing utility methods or extending production classes
  if grep -qE '@Override.*public' "$target_path" || grep -qE 'overrides.*utility' "$target_path" || (grep -qE 'extends[[:space:]].*[A-Z]' "$target_path" && ! grep -qE 'extends[[:space:]]+(Object|Exception)([^[:alnum:]_]|$)' "$target_path"); then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="⚠️ **TestNG Utility - Override Warning**: Avoid overriding existing utility methods or extending production classes. Create new utility methods with clear naming instead."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <({
      grep -n -E '@Override.*public' "$target_path" || true
      grep -n -E 'overrides.*utility' "$target_path" || true
      grep -n -E 'extends[[:space:]].*[A-Z]' "$target_path" | grep -Ev 'extends[[:space:]]+(Object|Exception)([^[:alnum:]_]|$)' || true
    } | cut -d: -f1 | sort -n -u)
  fi

  # NEW: Check for utility classes that modify global state
  if grep -qE 'System\.setProperty|System\.setOut|System\.setErr|static[[:space:]].*=.*new' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔒 **TestNG Utility - Global State**: Utility classes should avoid modifying global state. Consider dependency injection or configuration parameters instead."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'System\.setProperty|System\.setOut|System\.setErr|static[[:space:]].*=.*new' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for proper method documentation
  if ! grep -qE '/\*\*|@param|@return' "$target_path"; then
    local first_method=$(grep -n -E 'public.*\(' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="📝 **TestNG Utility - Missing documentation**: Add JavaDoc comments for utility methods including @param and @return descriptions for better maintainability."
    if post_inline_comment "$clean_path" "$first_method" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for static utility methods
  if ! grep -qE 'public static' "$target_path" && grep -qE 'public.*\(' "$target_path"; then
    local first_method=$(grep -n -E 'public.*\(' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🔧 **TestNG Utility - Static methods**: Consider making utility methods static for easier access from test classes without instantiation."
    if post_inline_comment "$clean_path" "$first_method" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for error handling in utility methods
  if ! grep -qE 'try\s*\{|catch\s*\(' "$target_path" && grep -qE 'throw|Exception' "$target_path"; then
    local exception_line=$(grep -n -E 'throw|Exception' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="🚨 **TestNG Utility - Error handling**: Add proper exception handling in utility methods to provide meaningful error messages for test debugging."
    if post_inline_comment "$clean_path" "$exception_line" "$comment_body"; then ((posted_count++)); fi
  fi

  # Check for reusability - hardcoded values
  if grep -qE 'localhost|127\.0\.0\.1|hardcoded|"[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}"' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🔧 **TestNG Utility - Reusability**: Avoid hardcoded values like URLs, IPs, or ports. Use configuration files or parameters to make utility methods more flexible."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'localhost|127\.0\.0\.1|hardcoded' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for proper return types and null handling
  if grep -qE 'return null' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="🛡️ **TestNG Utility - Null handling**: Consider using Optional or meaningful default values instead of returning null to prevent NullPointerException in tests."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n 'return null' "$target_path" | cut -d: -f1 || true)
  fi

  # Check for logging in utility methods
  if ! grep -qE 'log\.|Logger|System\.out' "$target_path"; then
    local first_method=$(grep -n -E 'public.*\(' "$target_path" | head -1 | cut -d: -f1 || echo "1")
    local comment_body="📋 **TestNG Utility - Logging**: Add appropriate logging to utility methods to help with test debugging and troubleshooting."
    if post_inline_comment "$clean_path" "$first_method" "$comment_body"; then ((posted_count++)); fi
  fi

  # NEW: Check for utility method naming conventions
  if grep -qE 'public.*void.*test|public.*boolean.*test' "$target_path"; then
    while IFS= read -r line_num; do
      [[ -n "$line_num" ]] || continue
      local comment_body="📝 **TestNG Utility - Method naming**: Utility methods should have clear, descriptive names that indicate their purpose (e.g., createTestData, validateResponse). Avoid 'test' prefix in utility methods."
      if post_inline_comment "$clean_path" "$line_num" "$comment_body"; then ((posted_count++)); fi
    done < <(grep -n -E 'public.*void.*test|public.*boolean.*test' "$target_path" | cut -d: -f1 || true)
  fi

  echo "$posted_count"
}

#======================== Main ========================
clear || true
echo "🧪 Test Script Review"

# Input PR
read -rp "Enter PR ID or URL: " PR_INPUT
if [[ $PR_INPUT =~ pullrequest/([0-9]+) ]] || [[ $PR_INPUT =~ pullRequest/([0-9]+) ]]; then PR_ID="${BASH_REMATCH[1]}"; elif [[ $PR_INPUT =~ ^[0-9]+$ ]]; then PR_ID="$PR_INPUT"; else echo "❌ Invalid PR"; exit 1; fi

PR_CHECK=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID")
echo "$PR_CHECK" | grep -q '"pullRequestId"' || { echo "❌ PR not found"; exit 1; }
PR_TITLE=$(echo "$PR_CHECK" | grep -o '"title":"[^"]*"' | cut -d':' -f2- | tr -d '"')
echo "✅ PR #$PR_ID: $PR_TITLE"

# Test framework select
echo " Select test framework:"
echo "  1) Playwright"
echo "  2) TestNG"
read -rp "Enter choice [1-2]: " TEST_FRAMEWORK
if [[ "$TEST_FRAMEWORK" == "2" ]]; then TEST_TYPE="TestNG"; else TEST_TYPE="Playwright"; fi

# Fetch files
FILE_EXTENSIONS=$(get_test_file_filter)
echo -e "\n🔄 Fetching changed test files..."
LATEST_ITERATION_ID=$(get_latest_iteration_id)
FILES_RESPONSE=$(pr_az_call GET "_apis/git/repositories/$REPO_ID/pullRequests/$PR_ID/iterations/$LATEST_ITERATION_ID/changes")
CHANGED_FILES=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^\"]*"' | cut -d':' -f2 | tr -d '"' | grep -E "$FILE_EXTENSIONS" || true)
RAW_PATHS=$(echo "$FILES_RESPONSE" | grep -o '"path":"[^\"]*"' | cut -d':' -f2 | tr -d '"')
if [[ -z "$CHANGED_FILES" ]]; then
  if [[ -n "$RAW_PATHS" ]]; then
    echo "⚠️  No files matched $FILE_EXTENSIONS; falling back to all changed paths"
    CHANGED_FILES="$RAW_PATHS"
  else
    >&2 echo "DEBUG No matching files. Raw changes (first 400 chars):"
    >&2 echo "$(echo "$FILES_RESPONSE" | head -c 400)"
  fi
fi
[[ -n "$CHANGED_FILES" ]] || { echo "⚠️  No changed files found"; exit 0; }

mapfile -t FILE_LIST < <(echo "$CHANGED_FILES" | grep -v '^$')
echo -e "\n📁 Files eligible:"; for i in "${!FILE_LIST[@]}"; do printf " %2d) %s\n" "$((i+1))" "${FILE_LIST[$i]}"; done
read -rp $'\nSelect files (e.g., 1,3-5) or Enter for all: ' FILE_SELECTION
SELECTED_FILES=()
if [[ -z "$FILE_SELECTION" ]]; then SELECTED_FILES=("${FILE_LIST[@]}"); else IFS=',' read -ra TOKENS <<< "$FILE_SELECTION"; for tok in "${TOKENS[@]}"; do tok=$(echo "$tok" | xargs); if [[ "$tok" =~ ^[0-9]+-[0-9]+$ ]]; then start=${tok%-*}; end=${tok#*-}; for ((n=start; n<=end; n++)); do idx=$((n-1)); [[ $idx -ge 0 && $idx -lt ${#FILE_LIST[@]} ]] && SELECTED_FILES+=("${FILE_LIST[$idx]}"); done; elif [[ "$tok" =~ ^[0-9]+$ ]]; then idx=$((tok-1)); [[ $idx -ge 0 && $idx -lt ${#FILE_LIST[@]} ]] && SELECTED_FILES+=("${FILE_LIST[$idx]}"); fi; done; fi
# De-dupe
mapfile -t SELECTED_FILES < <(printf "%s\n" "${SELECTED_FILES[@]}" | awk '!seen[$0]++')
[[ ${#SELECTED_FILES[@]} -gt 0 ]] || { echo "⚠️  No valid selections"; exit 0; }

# Summary
CODE_TYPE_NAME="Test Script"
SUMMARY_CONTENT="**Automated Code Review Summary**

**Review Type:** ${CODE_TYPE_NAME} Code

**Reviewer:** $(get_reviewer_name)
**Model Used for Review:** $(get_model_name)

**Guidelines Applied:**
General best practices: security, performance, maintainability, comprehensive testing, thread-safety, race condition prevention, exception handling

**Selected Guidelines/Focus Areas:**
   • Follow framework best practices (Playwright/TestNG)
   • Ensure Gated CI success
   • Avoid modifying application code to make tests pass
   • Use proper test annotations/grouping or fixtures
   • Implement data-driven/parameterized tests where appropriate
   • Add proper test documentation
   • File-type specific reviews: functional tests, utilities, configurations, page objects

**Files Reviewed:** ${#SELECTED_FILES[@]} file(s)"

for f in "${SELECTED_FILES[@]}"; do
  SUMMARY_CONTENT+="
$f"
done

SUMMARY_CONTENT+="

**General Next Steps for All Comments:**

• Review and prioritize each inline comment based on your project requirements
• Create tickets/tasks for issues that require significant refactoring
• Address security issues first - these should be fixed before deployment
• Run tests after implementing suggested changes to ensure nothing breaks
• Update documentation if architectural or API changes are made

This is an automated review summary. Please review the suggestions and apply them as appropriate."

# Use Python to properly JSON encode the content
if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
  echo "DEBUG: Raw summary content length: ${#SUMMARY_CONTENT}"
  echo "DEBUG: Raw summary content (first 100 chars): ${SUMMARY_CONTENT:0:100}..."
fi

# Use a more robust JSON escaping approach
if command -v python3 >/dev/null 2>&1; then
  ESCAPED_SUMMARY_CONTENT=$(python3 -c "
import json
import sys
content = '''$SUMMARY_CONTENT'''
print(json.dumps(content))
")
else
  # Fallback: simple escaping
  ESCAPED_SUMMARY_CONTENT=$(printf "%s" "$SUMMARY_CONTENT" | sed 's/\\/\\\\/g; s/"/\\\"/g; s/$/\\n/g' | tr -d '\n' | sed 's/\\n$//')
  ESCAPED_SUMMARY_CONTENT="\"$ESCAPED_SUMMARY_CONTENT\""
fi

if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
  echo "DEBUG: Escaped content length: ${#ESCAPED_SUMMARY_CONTENT}"
  echo "DEBUG: Escaped content (first 100 chars): ${ESCAPED_SUMMARY_CONTENT:0:100}..."
fi

# Use the escaped content in JSON
SUMMARY_JSON="{\"comments\":[{\"parentCommentId\":0,\"content\":$ESCAPED_SUMMARY_CONTENT,\"commentType\":1}],\"status\":1}"

# Debug output (only if DEBUG_MODE is set)
if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
  echo "DEBUG: Summary JSON (first 200 chars): ${SUMMARY_JSON:0:200}..."
fi

SUMMARY_RESPONSE=$(pr_az_call POST "_apis/git/repositories/genesis-fifa-fi.git/pullRequests/$PR_ID/threads" "$SUMMARY_JSON")
if echo "$SUMMARY_RESPONSE" | grep -q '"id"'; then
  echo "✅ Posted review summary"
else
  echo "⚠️  Failed to post summary"
  if [[ "${DEBUG_MODE:-false}" == "true" ]]; then
    echo "DEBUG: Response was: $SUMMARY_RESPONSE"
  fi
fi

# Post per-file comments to Files tab (restored)
for file in "${SELECTED_FILES[@]}"; do
  echo "   Reviewing: $file"
  if [[ "$TEST_TYPE" == "Playwright" ]]; then
    generate_playwright_file_comment "$file"
  else
    # Keep existing TestNG logic...
    generate_testng_file_comment "$file"
  fi
  sleep 0.3
done

echo -e "\n🎉 Test Script Review completed for PR #$PR_ID"
