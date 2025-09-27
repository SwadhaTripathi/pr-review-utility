#!/usr/bin/env bash

# Orchestrator for PR Review. Routes to specific review scripts by code type.
# Usage: run this script and follow prompts.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load env and validate connectivity first
if [[ -f "$SCRIPT_DIR/env_loader.sh" ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/env_loader.sh"
  # load_env is invoked automatically when sourced; ensure required vars
  validate_env_variables
  # Normalize repo id (strip project prefix if present)
  REPO_ID="${REPO##*/}"
  echo "🔍 Verifying Azure DevOps connectivity..."
  # Build repo API URL similar to monolithic script
  local_repo_url="$AZURE_ORG/$PROJECT/_apis/git/repositories/$REPO_ID"
  http_code=$(curl -s -o /dev/null -w "%{http_code}" -H "$(get_auth_header)" -H "Content-Type: application/json" "$local_repo_url?api-version=${API_VERSION:-6.0}")
  if [[ "$http_code" != "200" ]]; then
    echo "❌ Azure DevOps connectivity failed (HTTP $http_code). Check AZURE_* env in .env."
    exit 1
  fi
  echo "✅ Azure connectivity verified"
else
  echo "❌ Missing env_loader.sh in $SCRIPT_DIR; cannot load Azure environment." >&2
  exit 1
fi

echo "==== PR Review Manager ===="
echo "Select review type:"
echo "  1) Backend Code Review (Java/Python/proto/YAML)"
echo "  2) Frontend Code Review (TS/JS/React/CSS/HTML)"
echo "  3) Test Script Review (Playwright/TestNG)"
read -rp "Enter choice [1-3]: " CHOICE

if [[ "$CHOICE" == "1" ]]; then
  echo " Backend Review Focus Areas:"
  echo "  1) Security vulnerabilities and best practices"
  echo "  2) Code quality and maintainability"
  echo "  3) Performance optimization"
  echo "  4) Testing coverage and quality"
  echo "  5) Documentation and comments"
  echo "  6) Architecture and design patterns"
  echo "  7) Error handling and edge cases"
  echo "  8) Thread-safety and concurrency"
  echo "  9) Race condition prevention"
  echo " 10) Exception handling and recovery"
  read -rp "Enter focus areas (e.g., 1,2,4) or press Enter for all: " FOCUS_AREAS
  export FOCUS_AREAS
  bash "$SCRIPT_DIR/Backend_code_review.sh"
elif [[ "$CHOICE" == "2" ]]; then
  bash "$SCRIPT_DIR/Frontend_code_review.sh"
elif [[ "$CHOICE" == "3" ]]; then
  bash "$SCRIPT_DIR/Test_Script_Review.sh"
else
  echo "Invalid choice" >&2
  exit 1
fi
