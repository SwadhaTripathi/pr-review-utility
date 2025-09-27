#!/bin/bash

# =============================================================================
# Environment Configuration Loader
# =============================================================================
# This file provides functions to load environment variables from .env file
# Usage: source env_loader.sh
# =============================================================================

# Function to load environment variables from .env file
load_env() {
    # Guard to avoid duplicate loads/logs
    if [[ -n "${ENV_LOADED:-}" ]]; then
        return 0
    fi
    local env_file="${1:-.env}"

    if [ ! -f "$env_file" ]; then
        echo "⚠️  Warning: $env_file file not found!"
        echo "💡 Creating template .env file..."
        create_env_template "$env_file"
        echo "📝 Please edit $env_file with your Azure DevOps configuration"
        return 1
    fi

    echo "📋 Loading environment variables from $env_file..."

    # Load variables from .env file, ignoring comments and empty lines
    while IFS= read -r line || [ -n "$line" ]; do
        # Skip comments and empty lines
        if [[ "$line" =~ ^[[:space:]]*# ]] || [[ -z "${line// }" ]]; then
            continue
        fi

        # Export valid environment variable lines
        if [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
            export "$line"
            # Extract variable name for logging
            var_name=$(echo "$line" | cut -d'=' -f1)
            # echo "  ✅ Loaded: $var_name"
        fi
    done < "$env_file"

    # Validate required variables
    validate_env_variables || return 1

    # Mark as loaded to prevent duplicate logging on subsequent sources
    export ENV_LOADED=1
}

# Function to create a template .env file
create_env_template() {
    local env_file="$1"

    cat > "$env_file" << 'EOF'
# Azure DevOps Configuration
# =========================
# Your Azure DevOps Personal Access Token
AZURE_TOKEN=your_personal_access_token_here

# Azure DevOps Organization URL
AZURE_ORG=https://il-app-128/DefaultCollection

# Project and Repository Information
PROJECT=Genesis
REPO=Genesis/genesis-fifa-fi.git

# Default target branch for PRs
TARGET_BRANCH=master

# Optional: Custom API Version
API_VERSION=6.0

# Optional: Rate limiting delay (seconds)
RATE_LIMIT_DELAY=0.5

# Optional: Debug mode (true/false)
DEBUG_MODE=false
EOF

    echo "📝 Template .env file created at: $env_file"
}

# Function to validate required environment variables
validate_env_variables() {
    local missing_vars=()

    # Check required variables
    [ -z "$AZURE_TOKEN" ] && missing_vars+=("AZURE_TOKEN")
    [ -z "$AZURE_ORG" ] && missing_vars+=("AZURE_ORG")
    [ -z "$PROJECT" ] && missing_vars+=("PROJECT")
    [ -z "$REPO" ] && missing_vars+=("REPO")

    if [ ${#missing_vars[@]} -gt 0 ]; then
        echo "❌ Missing required environment variables:"
        for var in "${missing_vars[@]}"; do
            echo "   - $var"
        done
        echo ""
        echo "💡 Please update your .env file with the missing variables"
        return 1
    fi

    # Set defaults for optional variables
    export API_VERSION="${API_VERSION:-6.0}"
    export RATE_LIMIT_DELAY="${RATE_LIMIT_DELAY:-0.5}"
    export DEBUG_MODE="${DEBUG_MODE:-false}"
    export TARGET_BRANCH="${TARGET_BRANCH:-master}"

    # echo "✅ All required environment variables are set"

    # Show configuration summary if debug mode is enabled
    if [ "$DEBUG_MODE" = "true" ]; then
        echo ""
        echo "🔧 Configuration Summary:"
        echo "   AZURE_ORG: $AZURE_ORG"
        echo "   PROJECT: $PROJECT"
        echo "   REPO: $REPO"
        echo "   TARGET_BRANCH: $TARGET_BRANCH"
        echo "   API_VERSION: $API_VERSION"
        echo "   RATE_LIMIT_DELAY: ${RATE_LIMIT_DELAY}s"
        echo "   AZURE_TOKEN: ${AZURE_TOKEN:0:10}..." # Only show first 10 chars
    fi

    return 0
}

# Function to get Azure DevOps API URL
get_api_url() {
    echo "$AZURE_ORG/$PROJECT/_apis"
}

# Function to get repository API URL
get_repo_api_url() {
    echo "$(get_api_url)/git/repositories/$REPO"
}

# Function to get PR API URL
get_pr_api_url() {
    local pr_id="$1"
    echo "$(get_repo_api_url)/pullRequests/$pr_id"
}

# Function to get authorization header
get_auth_header() {
    echo "Authorization: Basic $(echo -n ":$AZURE_TOKEN" | base64)"
}

# Function to make Azure DevOps API call with proper headers
azure_api_call() {
    local method="$1"
    local endpoint="$2"
    local data="$3"

    # Construct full URL if endpoint is relative
    local url
    if [[ "$endpoint" =~ ^https?:// ]]; then
        url="$endpoint"
    else
        # Remove leading slash if present
        endpoint="${endpoint#/}"
        url="$AZURE_ORG/$PROJECT/$endpoint"
    fi

    local curl_args=(-s -X "$method" -H "$(get_auth_header)" -H "Content-Type: application/json")

    if [ -n "$data" ]; then
        curl_args+=(-d "$data")
    fi

    # Add API version if not already present
    if [[ "$url" != *"api-version="* ]]; then
        local separator="?"
        [[ "$url" == *"?"* ]] && separator="&"
        url="${url}${separator}api-version=$API_VERSION"
    fi

    curl "${curl_args[@]}" "$url"
}

# Function to sleep with rate limiting
rate_limit_sleep() {
    sleep "$RATE_LIMIT_DELAY"
}

# Auto-load environment if this script is sourced
if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
    # Script is being sourced
    load_env
fi
