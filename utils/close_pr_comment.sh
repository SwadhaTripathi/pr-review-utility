#!/bin/bash

# =============================================================================
# PR Comments Management Script (Close Comments)
# =============================================================================
# Description: Close all review comments from a specific user since Azure DevOps API doesn't support DELETE
# Usage: ./remove_pr_comments.sh [PR_ID] [USER_NAME]
# Actions: close (mark as resolved), hide (replace content with [DELETED])
# Author: Automated PR Review System
# =============================================================================

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load environment variables from .env file
source "$SCRIPT_DIR/env_loader.sh"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Function to display help
show_help() {
    echo -e "${CYAN}� PR Comments Management Tool${NC}"
    echo -e "${CYAN}==============================${NC}"
    echo ""
    echo "This script manages review comments since Azure DevOps API doesn't support DELETE."
    echo ""
    echo "Usage:"
    echo "  ./close_pr_comment.sh [PR_ID] [ACTION] [ARGS...]"
    echo ""
    echo "Actions:"
    echo "  close   - Close all threads (mark as resolved) [DEFAULT]"
    echo "  hide    - Replace comment content with [DELETED]"
    echo "  fetch_liked_comments - Fetch comments liked by the current user"
    echo "  reply_comment        - Reply to a review thread"
    echo "  read_replies         - Read replies for a specific comment (any user) or all replies in PR"
    echo ""
    echo "read_replies accepts:"
    echo "  • read_replies                 (list all replies in the PR)"
    echo "  • read_replies <THREAD_ID> <COMMENT_ID>"
    echo "  • read_replies <COMMENT_ID> (auto-detects thread)"
    echo "  • read_replies <THREAD_ID:COMMENT_ID>"
    echo "  • read_replies <PR comment URL with threadId & commentId>"
    echo ""
    echo "Examples:"
    echo "  ./close_pr_comment.sh 3566                          # Interactive mode"
    echo "  ./close_pr_comment.sh 3566 close                    # Close your comments"
    echo "  ./close_pr_comment.sh 3566 hide                     # Hide your comments"
    echo "  ./close_pr_comment.sh 3566 close \"Swadha Tripathi\" # Close specific user's comments"
    echo "  ./close_pr_comment.sh 3566 fetch_liked_comments     # Fetch liked comments by you"
    echo "  ./close_pr_comment.sh 3566 reply_comment 12345 \"Your reply here\" # Reply in thread 12345"
    echo "  ./close_pr_comment.sh 3566 read_replies             # List all replies in this PR"
    echo "  ./close_pr_comment.sh 3566 read_replies 12345 67890 # Read replies to comment 67890 in thread 12345"
    echo "  ./close_pr_comment.sh 3566 read_replies 67890       # Auto-detect thread for comment 67890"
    echo "  ./close_pr_comment.sh 3566 read_replies 12345:67890 # Combined argument"
    echo ""
}

# Function to extract PR ID from URL or use direct ID
extract_pr_id() {
    local input="$1"
    if [[ "$input" =~ pullrequest/([0-9]+) ]]; then
        echo "${BASH_REMATCH[1]}"
    elif [[ "$input" =~ ^[0-9]+$ ]]; then
        echo "$input"
    else
        echo ""
    fi
}

# Function to test Azure DevOps connectivity
test_connectivity() {
    echo -e "${BLUE}🔍 Testing Azure DevOps connectivity...${NC}"

    if [ -z "$AZURE_TOKEN" ]; then
        echo -e "${RED}❌ AZURE_TOKEN not found in .env file!${NC}"
        echo -e "${YELLOW}💡 Please update your .env file with a valid Azure DevOps Personal Access Token${NC}"
        exit 1
    fi

    # Test connectivity by trying to access the project
    RESPONSE=$(curl -s -w "%{http_code}" -o /dev/null \
      -H "$(get_auth_header)" \
      "$(get_api_url)/git/repositories")

    if [ "$RESPONSE" = "200" ]; then
        echo -e "${GREEN}✅ Azure DevOps connectivity test passed${NC}"
    else
        echo -e "${RED}❌ Azure DevOps connectivity test failed (HTTP $RESPONSE)${NC}"
        echo -e "${YELLOW}💡 Please check your .env configuration and network connectivity${NC}"
        exit 1
    fi
}

# Function to get user ID from existing PR comments
get_user_id_from_comments() {
    local pr_id="$1"
    local target_user_name="$2"

    echo -e "${BLUE}   Searching for user ID in existing PR comments...${NC}"

    # Get all threads from the PR
    THREADS_RESPONSE=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads")

    if echo "$THREADS_RESPONSE" | grep -q '"value"'; then
        # Create temporary Python script to find user ID from comments
        cat > /tmp/find_user_id.py << 'PYEOF'
import json
import sys

if len(sys.argv) < 2:
    target_name = ""
else:
    target_name = sys.argv[1].lower()

try:
    data = json.load(sys.stdin)
    threads = data.get('value', [])

    user_matches = {}

    for thread in threads:
        comments = thread.get('comments', [])
        for comment in comments:
            author = comment.get('author', {})
            author_name = author.get('displayName', '')
            author_id = author.get('id', '')

            if author_name and author_id:
                # If target name provided, match against it
                if target_name and target_name in author_name.lower():
                    print(f"FOUND_USER:{author_id}:{author_name}")
                    sys.exit(0)

                # Collect all unique users for fallback
                user_matches[author_id] = author_name

    # If no target name match found, show all users
    if user_matches:
        print("Available users in PR comments:")
        for user_id, name in user_matches.items():
            print(f"USER:{user_id}:{name}")
    else:
        print("No users found in PR comments")

except Exception as e:
    print(f'Error parsing comments: {e}')
    sys.exit(1)
PYEOF

        # Run the Python script
        RESULT=$(echo "$THREADS_RESPONSE" | python3 /tmp/find_user_id.py "$target_user_name")

        # Check if we found a specific user match
        if echo "$RESULT" | grep -q "FOUND_USER:"; then
            USER_INFO=$(echo "$RESULT" | grep "FOUND_USER:" | head -1)
            CURRENT_USER_ID=$(echo "$USER_INFO" | cut -d':' -f2)
            CURRENT_USER_NAME=$(echo "$USER_INFO" | cut -d':' -f3-)
            echo -e "${GREEN}✅ Found user in PR comments: $CURRENT_USER_NAME (ID: $CURRENT_USER_ID)${NC}"
            rm -f /tmp/find_user_id.py
            return 0
        else
            echo -e "${YELLOW}Available users in this PR:${NC}"
            echo "$RESULT" | grep "USER:" | while IFS=':' read -r _prefix user_id user_name; do
                echo -e "   ${CYAN}$user_name${NC} (ID: $user_id)"
            done

            echo ""
            printf "Enter the exact display name of the user whose comments you want to delete: "
            read -r SELECTED_USER_NAME

            if [ -n "$SELECTED_USER_NAME" ]; then
                # Try again with the selected user name
                RESULT2=$(echo "$THREADS_RESPONSE" | python3 /tmp/find_user_id.py "$SELECTED_USER_NAME")
                if echo "$RESULT2" | grep -q "FOUND_USER:"; then
                    USER_INFO=$(echo "$RESULT2" | grep "FOUND_USER:" | head -1)
                    CURRENT_USER_ID=$(echo "$USER_INFO" | cut -d':' -f2)
                    CURRENT_USER_NAME=$(echo "$USER_INFO" | cut -d':' -f3-)
                    echo -e "${GREEN}✅ Selected user: $CURRENT_USER_NAME (ID: $CURRENT_USER_ID)${NC}"
                    rm -f /tmp/find_user_id.py
                    return 0
                fi
            fi
        fi

        rm -f /tmp/find_user_id.py
    fi

    return 1
}

# Function to get current user information
get_current_user() {
    echo -e "${BLUE}👤 Getting current user information...${NC}"

    # Try multiple API endpoints to get user info
    local user_found=false

    # Method 1: Try connectionData API
    echo -e "${BLUE}   Trying connectionData API...${NC}"
    USER_RESPONSE=$(azure_api_call "GET" "_apis/connectionData")

    if echo "$USER_RESPONSE" | grep -q '"authenticatedUser"'; then
        # Extract user info from connectionData response
        CURRENT_USER_NAME=$(echo "$USER_RESPONSE" | grep -o '"displayName":"[^"]*"' | head -1 | cut -d'"' -f4)
        CURRENT_USER_ID=$(echo "$USER_RESPONSE" | grep -o '"id":"[^"]*"' | head -1 | cut -d'"' -f4)

        # If we couldn't get the display name, try to extract from descriptor
        if [ -z "$CURRENT_USER_NAME" ]; then
            CURRENT_USER_NAME=$(echo "$USER_RESPONSE" | grep -o '"providerDisplayName":"[^"]*"' | head -1 | cut -d'"' -f4)
        fi

        if [ -n "$CURRENT_USER_NAME" ] && [ -n "$CURRENT_USER_ID" ]; then
            echo -e "${GREEN}✅ Current user from connectionData: $CURRENT_USER_NAME (ID: $CURRENT_USER_ID)${NC}"
            user_found=true
        fi
    fi

    # Method 2: Try profile API if connectionData failed
    if [ "$user_found" = false ]; then
        echo -e "${BLUE}   Trying profile API...${NC}"
        PROFILE_RESPONSE=$(azure_api_call "GET" "_apis/profile/profiles/me")

        if echo "$PROFILE_RESPONSE" | grep -q '"displayName"'; then
            CURRENT_USER_NAME=$(echo "$PROFILE_RESPONSE" | grep -o '"displayName":"[^"]*"' | head -1 | cut -d'"' -f4)
            CURRENT_USER_ID=$(echo "$PROFILE_RESPONSE" | grep -o '"id":"[^"]*"' | head -1 | cut -d'"' -f4)

            if [ -n "$CURRENT_USER_NAME" ] && [ -n "$CURRENT_USER_ID" ]; then
                echo -e "${GREEN}✅ Current user from profile: $CURRENT_USER_NAME (ID: $CURRENT_USER_ID)${NC}"
                user_found=true
            fi
        fi
    fi

    # Method 3: Get user info from existing PR comments if manual user name is provided
    if [ -n "$MANUAL_USER_NAME" ] || [ "$user_found" = false ]; then
        echo -e "${BLUE}   Getting user ID from PR comments...${NC}"
        get_user_id_from_comments "$PR_ID" "$MANUAL_USER_NAME"
        if [ $? -eq 0 ]; then
            user_found=true
        fi
    fi

    # Fallback if all methods failed
    if [ "$user_found" = false ]; then
        echo -e "${YELLOW}⚠️  All user identification methods failed. Please provide user name manually.${NC}"
        printf "Enter your Azure DevOps display name: "
        read -r MANUAL_USER_NAME
        if [ -n "$MANUAL_USER_NAME" ]; then
            get_user_id_from_comments "$PR_ID" "$MANUAL_USER_NAME"
        else
            echo -e "${RED}❌ Cannot identify user. Exiting.${NC}"
            exit 1
        fi
    fi
}

# Function to get PR information
get_pr_info() {
    local pr_id="$1"

    echo -e "${BLUE}📋 Getting PR information for PR #$pr_id...${NC}"

    PR_RESPONSE=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")")

    if echo "$PR_RESPONSE" | grep -q '"pullRequestId"'; then
        PR_TITLE=$(echo "$PR_RESPONSE" | grep -o '"title":"[^"]*"' | cut -d'"' -f4)
        PR_STATUS=$(echo "$PR_RESPONSE" | grep -o '"status":"[^"]*"' | cut -d'"' -f4)
        echo -e "${GREEN}✅ Found PR #$pr_id: $PR_TITLE (Status: $PR_STATUS)${NC}"
        return 0
    else
        echo -e "${RED}❌ PR #$pr_id not found!${NC}"
        return 1
    fi
}

# Function to get all review threads for the PR
get_review_threads() {
    local pr_id="$1"

    echo -e "${BLUE}🔍 Getting review threads for PR #$pr_id...${NC}" >&2

    THREADS_RESPONSE=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads")

    if echo "$THREADS_RESPONSE" | grep -q '"value"'; then
        echo "$THREADS_RESPONSE"
    else
        echo -e "${RED}❌ Failed to get review threads${NC}" >&2
        return 1
    fi
}

# Function to close a thread (mark as resolved)
close_thread() {
    local pr_id="$1"
    local thread_id="$2"

    # Status 4 = Closed/Resolved
    CLOSE_JSON='{"status": 4}'

    RESPONSE=$(curl -s -w "%{http_code}" -o /dev/null -X PATCH \
      -H "Content-Type: application/json" \
      -H "$(get_auth_header)" \
      -d "$CLOSE_JSON" \
      "$(get_pr_api_url "$pr_id")/threads/$thread_id?api-version=$API_VERSION")

    if [ "$RESPONSE" = "200" ]; then
        return 0
    else
        return 1
    fi
}

# Function to hide a comment (replace content)
hide_comment() {
    local pr_id="$1"
    local thread_id="$2"
    local comment_id="$3"

    # Replace comment content with [DELETED] marker
    HIDE_JSON='{"content": "[DELETED - Automated cleanup]"}'

    RESPONSE=$(curl -s -w "%{http_code}" -o /dev/null -X PATCH \
      -H "Content-Type: application/json" \
      -H "$(get_auth_header)" \
      -d "$HIDE_JSON" \
      "$(get_pr_api_url "$pr_id")/threads/$thread_id/comments/$comment_id?api-version=$API_VERSION")

    if [ "$RESPONSE" = "200" ]; then
        return 0
    else
        return 1
    fi
}

# Fetch comments liked by the user (using the like button)
fetch_liked_comments() {
    local pr_id="$1"
    local user_id="$2"
    echo -e "${BLUE}🔍 Fetching liked comments for PR #$pr_id by user $user_id...${NC}"

    local threads_json
    threads_json=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads")

    if ! echo "$threads_json" | grep -q '"value"'; then
        echo -e "${RED}❌ Failed to fetch threads for PR #$pr_id${NC}"
        return 1
    fi

    # Use a temporary Python script to parse and print liked comments robustly
    cat > /tmp/liked_comments.py << 'PYEOF'
import json, sys

user_id = sys.argv[1]


def user_liked(users_liked, uid):
    if not users_liked:
        return False
    for u in users_liked:
        if isinstance(u, str) and u == uid:
            return True
        if isinstance(u, dict) and (u.get('id') == uid or u.get('uniqueName') == uid or u.get('descriptor') == uid):
            return True
    return False

try:
    data = json.load(sys.stdin)
    threads = data.get('value', [])
    results = []
    for t in threads:
        thread_id = t.get('id')
        for c in (t.get('comments') or []):
            if user_liked(c.get('usersLiked'), user_id):
                author = c.get('author') or {}
                results.append({
                    'thread_id': thread_id,
                    'comment_id': c.get('id'),
                    'parent_comment_id': c.get('parentCommentId'),
                    'author': author.get('displayName') or author.get('uniqueName') or author.get('id'),
                    'content': (c.get('content') or '').strip()
                })
    if not results:
        print('No liked comments found for this user.')
    else:
        for r in results:
            content = r['content']
            if len(content) > 140:
                content = content[:137] + '...'
            print(f"Thread {r['thread_id']} | Comment {r['comment_id']} (parent {r['parent_comment_id']}) | Author: {r['author']}\n  {content}")
except Exception as e:
    print(f"Error processing liked comments: {e}")
    sys.exit(1)
PYEOF

    # Pipe the threads JSON into the parser
    printf '%s' "$threads_json" | python3 /tmp/liked_comments.py "$user_id"

    # Cleanup
    rm -f /tmp/liked_comments.py
}

# Reply to a review comment using Azure API (post a new comment to an existing thread)
reply_to_comment() {
    local pr_id="$1"
    local thread_id="$2"
    shift 2
    local reply_content="$*"

    if [ -z "$thread_id" ] || [ -z "$reply_content" ]; then
        echo -e "${RED}❌ THREAD_ID and REPLY_CONTENT required for reply_comment action${NC}"
        return 1
    fi

    echo -e "${BLUE}💬 Replying in thread $thread_id for PR #$pr_id...${NC}"

    # Build JSON safely via Python to ensure proper escaping
    local reply_json
    reply_json=$(python3 - << 'PYEOF' "$reply_content"
import json, sys
print(json.dumps({"content": sys.argv[1], "commentType": "text"}))
PYEOF
)

    local response
    response=$(azure_api_call "POST" "$(get_pr_api_url "$pr_id")/threads/$thread_id/comments" "$reply_json")

    if echo "$response" | grep -q '"id"'; then
        # Try to extract new comment id
        local new_comment_id
        new_comment_id=$(echo "$response" | grep -o '"id":[0-9]\+' | head -1 | cut -d: -f2)
        echo -e "${GREEN}✅ Reply posted successfully (Comment ID: ${new_comment_id:-unknown})${NC}"
        return 0
    else
        echo -e "${RED}❌ Failed to post reply. Response: $response${NC}"
        return 1
    fi
}

# Helper: find threadId given a commentId by scanning all threads in the PR
find_thread_for_comment() {
    local pr_id="$1"
    local comment_id="$2"

    local threads_json
    threads_json=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads")
    if ! echo "$threads_json" | grep -q '"value"'; then
        echo ""; return 1
    fi

    # Use a temporary Python script to avoid heredoc pitfalls
    cat > /tmp/find_thread_for_comment.py << 'PYEOF'
import json, sys
needle = sys.argv[1]
try:
    needle = int(needle)
except Exception:
    pass
try:
    data = json.load(sys.stdin)
    for t in data.get('value', []):
        tid = t.get('id')
        for c in (t.get('comments') or []):
            if c.get('id') == needle:
                print(tid)
                raise SystemExit(0)
    raise SystemExit(2)
except SystemExit as e:
    sys.exit(e.code)
except Exception:
    sys.exit(3)
PYEOF

    local detected
    detected=$(printf '%s' "$threads_json" | python3 /tmp/find_thread_for_comment.py "$comment_id")
    local rc=$?
    rm -f /tmp/find_thread_for_comment.py
    if [ $rc -eq 0 ]; then
        echo "$detected"
        return 0
    else
        return 1
    fi
}

# Read replies for a specific comment (by any user)
read_replies_for_comment() {
    local pr_id="$1"
    local thread_id="$2"
    local comment_id="$3"

    # If only comment_id provided, try to auto-detect thread_id
    if [ -z "$thread_id" ] && [ -n "$comment_id" ]; then
        thread_id=$(find_thread_for_comment "$pr_id" "$comment_id") || true
        if [ -z "$thread_id" ]; then
            echo -e "${RED}❌ Could not auto-detect thread for comment ID: $comment_id${NC}"
            echo -e "${YELLOW}💡 Provide both THREAD_ID and COMMENT_ID, or a valid PR comment URL${NC}"
            return 1
        fi
        echo -e "${BLUE}🔎 Auto-detected thread $thread_id for comment $comment_id${NC}"
    fi

    if [ -z "$thread_id" ] || [ -z "$comment_id" ]; then
        echo -e "${RED}❌ THREAD_ID and COMMENT_ID are required for read_replies${NC}"
        return 1
    fi

    echo -e "${BLUE}📖 Reading replies to comment $comment_id in thread $thread_id for PR #$pr_id...${NC}"

    local comments_json
    comments_json=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads/$thread_id/comments")

    if ! echo "$comments_json" | grep -q '"value"'; then
        echo -e "${RED}❌ Failed to fetch comments for thread $thread_id${NC}"
        return 1
    fi

    # Parse and print replies
    cat > /tmp/read_replies.py << 'PYEOF'
import json, sys

parent_id = sys.argv[1]
try:
    parent_id = int(parent_id)
except Exception:
    pass

try:
    data = json.load(sys.stdin)
    comments = data.get('value') or data.get('comments') or []
    replies = []
    for c in comments:
        if c.get('parentCommentId') == parent_id:
            author = c.get('author') or {}
            replies.append({
                'id': c.get('id'),
                'author': author.get('displayName') or author.get('uniqueName') or author.get('id'),
                'isDeleted': c.get('isDeleted'),
                'publishedDate': c.get('publishedDate') or c.get('lastUpdatedDate'),
                'content': (c.get('content') or '').strip()
            })
    if not replies:
        print('No replies found for this comment.')
    else:
        print(f"Found {len(replies)} repl" + ("y" if len(replies)==1 else "ies") + ":")
        for r in replies:
            content = r['content']
            if len(content) > 200:
                content = content[:197] + '...'
            print(f"- Reply {r['id']} by {r['author']} at {r['publishedDate']}\n  {content}")
except Exception as e:
    print(f"Error processing replies: {e}")
    sys.exit(1)
PYEOF

    printf '%s' "$comments_json" | python3 /tmp/read_replies.py "$comment_id"
    rm -f /tmp/read_replies.py
}

# List all replies across the entire PR
read_all_replies_for_pr() {
    local pr_id="$1"

    echo -e "${BLUE}📖 Listing all replies for PR #$pr_id...${NC}"

    local threads_json
    threads_json=$(azure_api_call "GET" "$(get_pr_api_url "$pr_id")/threads")
    if ! echo "$threads_json" | grep -q '"value"'; then
        echo -e "${RED}❌ Failed to fetch threads for PR #$pr_id${NC}"
        return 1
    fi

    cat > /tmp/read_all_replies.py << 'PYEOF'
import json, sys

def short(s, n=200):
    s = (s or '').strip()
    return s if len(s) <= n else s[:n-3] + '...'

try:
    data = json.load(sys.stdin)
    threads = data.get('value', [])
    total = 0
    for t in threads:
        tid = t.get('id')
        replies = []
        for c in (t.get('comments') or []):
            pid = c.get('parentCommentId')
            if pid and pid != 0:
                author = c.get('author') or {}
                replies.append({
                    'id': c.get('id'),
                    'parent': pid,
                    'author': author.get('displayName') or author.get('uniqueName') or author.get('id'),
                    'publishedDate': c.get('publishedDate') or c.get('lastUpdatedDate'),
                    'content': short(c.get('content'))
                })
        if replies:
            print(f"Thread {tid} — {len(replies)} repl" + ("y" if len(replies)==1 else "ies"))
            for r in replies:
                print(f"  Parent {r['parent']} | Reply {r['id']} by {r['author']} at {r['publishedDate']}")
                print(f"    {r['content']}")
            total += len(replies)
    if total == 0:
        print('No replies found in this PR.')
    else:
        print(f"\nTotal replies: {total}")
except Exception as e:
    print(f"Error processing threads: {e}")
    sys.exit(1)
PYEOF

    printf '%s' "$threads_json" | python3 /tmp/read_all_replies.py
    rm -f /tmp/read_all_replies.py
}

# Function to manage user comments
manage_user_comments() {
    local pr_id="$1"
    local user_id="$2"
    local user_name="$3"
    local action="${4:-close}"  # Default to close if no action specified

    echo -e "${BLUE}� Managing comments from user: $user_name (Action: $action)...${NC}"

    # Get all threads
    THREADS_JSON=$(get_review_threads "$pr_id")
    if [ $? -ne 0 ]; then
        return 1
    fi

    # Parse threads and find those created by the target user
    cat > /tmp/process_threads.py << 'PYEOF'
import json
import sys

if len(sys.argv) != 2:
    print("Usage: python3 process_threads.py <user_id>")
    sys.exit(1)

user_id = sys.argv[1]

try:
    data = json.load(sys.stdin)
    threads = data.get('value', [])
    user_threads = []

    print(f"Debug: Looking for user ID: {user_id}")
    print(f"Debug: Total threads found: {len(threads)}")

    for thread in threads:
        comments = thread.get('comments', [])
        if comments and len(comments) > 0:
            first_comment = comments[0]
            author = first_comment.get('author', {})
            author_id = author.get('id', '')
            author_name = author.get('displayName', '')

            if author_id == user_id:
                thread_context = thread.get('threadContext') or {}
                user_threads.append({
                    'thread_id': thread.get('id'),
                    'comment_id': first_comment.get('id'),
                    'content': first_comment.get('content', '')[:100] + '...' if len(first_comment.get('content', '')) > 100 else first_comment.get('content', ''),
                    'threadContext': thread_context
                })

    if user_threads:
        print(f'Found {len(user_threads)} threads to process:')
        for i, thread in enumerate(user_threads, 1):
            file_path = thread['threadContext'].get('filePath', 'General comment')
            print(f'{i}. Thread ID: {thread["thread_id"]} - File: {file_path}')
            print(f'   Content: {thread["content"]}')

        # Output thread IDs for processing
        for thread in user_threads:
            print(f'PROCESS_THREAD:{thread["thread_id"]}:{thread["comment_id"]}')
    else:
        print(f'No threads found for user ID: {user_id}')

except Exception as e:
    print(f'Error parsing threads: {e}')
    sys.exit(1)
PYEOF

    # Run the Python script
    echo "$THREADS_JSON" | python3 /tmp/process_threads.py "$user_id" > /tmp/threads_to_process.txt 2>&1

    # Check if we found any threads
    if ! grep -q "PROCESS_THREAD:" /tmp/threads_to_process.txt 2>/dev/null; then
        echo -e "${YELLOW}ℹ️  No comments found from user: $user_name${NC}"
        return 0
    fi

    # Show what we found (excluding PROCESS_THREAD lines)
    grep -v "PROCESS_THREAD:" /tmp/threads_to_process.txt
    echo ""

    # Ask for confirmation
    case "$action" in
        "close")
            echo -e "${YELLOW}⚠️  This will mark all threads as CLOSED/RESOLVED (they will still be visible but marked as resolved).${NC}"
            ;;
        "hide")
            echo -e "${YELLOW}⚠️  This will replace comment content with [DELETED] (original content will be lost).${NC}"
            ;;
    esac

    printf "Do you want to proceed? [y/N]: "
    read -r confirmation

    if [[ ! "$confirmation" =~ ^[Yy]$ ]]; then
        echo -e "${YELLOW}❌ Operation cancelled by user${NC}"
        return 0
    fi

    # Process threads
    processed_count=0
    failed_count=0

    while IFS= read -r line; do
        if [[ "$line" =~ PROCESS_THREAD:([0-9]+):([0-9]+) ]]; then
            thread_id="${BASH_REMATCH[1]}"
            comment_id="${BASH_REMATCH[2]}"

            case "$action" in
                "close")
                    echo -n "Closing thread $thread_id... "
                    if close_thread "$pr_id" "$thread_id"; then
                        echo -e "${GREEN}✅ Closed${NC}"
                        ((processed_count++))
                    else
                        echo -e "${RED}❌ Failed${NC}"
                        ((failed_count++))
                    fi
                    ;;
                "hide")
                    echo -n "Hiding comment in thread $thread_id... "
                    if hide_comment "$pr_id" "$thread_id" "$comment_id"; then
                        echo -e "${GREEN}✅ Hidden${NC}"
                        ((processed_count++))
                    else
                        echo -e "${RED}❌ Failed${NC}"
                        ((failed_count++))
                    fi
                    ;;
            esac

            # Rate limiting to avoid overwhelming the API
            sleep 0.2
        fi
    done < /tmp/threads_to_process.txt

    # Summary
    echo ""
    echo -e "${GREEN}✅ Operation complete:${NC}"
    echo -e "   ${GREEN}Successfully processed: $processed_count threads${NC}"
    if [ $failed_count -gt 0 ]; then
        echo -e "   ${RED}Failed to process: $failed_count threads${NC}"
    fi

    # Cleanup
    rm -f /tmp/threads_to_process.txt /tmp/process_threads.py
}

# Main function
main() {
    echo -e "${PURPLE}� PR Comments Management Tool${NC}"
    echo -e "${PURPLE}==============================${NC}"
    echo ""

    # Check if help is requested
    if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
        show_help
        exit 0
    fi

    # Get PR ID from command line argument or prompt user
    if [ -n "$1" ]; then
        PR_INPUT="$1"
    else
        printf "Enter PR ID or URL: "
        read -r PR_INPUT
    fi

    if [ -z "$PR_INPUT" ]; then
        echo -e "${RED}❌ PR ID is required${NC}"
        show_help
        exit 1
    fi

    # Get action from second argument
    if [ -n "$2" ]; then
        ACTION="$2"
        if [[ ! "$ACTION" =~ ^(close|hide|fetch_liked_comments|reply_comment|read_replies)$ ]]; then
            echo -e "${RED}❌ Invalid action: $ACTION. Must be 'close', 'hide', 'fetch_liked_comments', 'reply_comment' or 'read_replies'${NC}"
            show_help
            exit 1
        fi
    else
        echo "Select action:"
        echo "1. close - Mark threads as resolved (recommended)"
        echo "2. hide - Replace comment content with [DELETED]"
        echo "3. fetch_liked_comments - Show comments you liked"
        echo "4. reply_comment - Reply in a review thread"
        echo "5. read_replies - Read replies to a specific comment"
        printf "Choose [1-5] or enter action name: "
        read -r user_choice

        case "$user_choice" in
            1|"close") ACTION="close" ;;
            2|"hide") ACTION="hide" ;;
            3|"fetch_liked_comments") ACTION="fetch_liked_comments" ;;
            4|"reply_comment") ACTION="reply_comment" ;;
            5|"read_replies") ACTION="read_replies" ;;
            *)
                echo -e "${RED}❌ Invalid choice: $user_choice${NC}"
                exit 1
                ;;
        esac
    fi

    # Extract PR ID
    PR_ID=$(extract_pr_id "$PR_INPUT")
    if [ -z "$PR_ID" ]; then
        echo -e "${RED}❌ Invalid PR ID or URL format${NC}"
        exit 1
    fi

    echo -e "${GREEN}✅ Using PR ID: $PR_ID${NC}"
    echo -e "${BLUE}🔧 Action: $ACTION${NC}"

    # Test connectivity
    test_connectivity

    # Get PR information first
    if ! get_pr_info "$PR_ID"; then
        exit 1
    fi

    # Handle action-specific argument parsing and flows
    case "$ACTION" in
        "reply_comment")
            # Args: PR_ID reply_comment THREAD_ID "REPLY CONTENT..."
            THREAD_ID="$3"
            if [ -z "$THREAD_ID" ]; then
                echo -e "${RED}❌ THREAD_ID is required for reply_comment${NC}"
                exit 1
            fi
            # Build content from all remaining args starting position 4
            REPLY_CONTENT="${*:4}"
            if [ -z "$REPLY_CONTENT" ]; then
                echo -e "${RED}❌ REPLY_CONTENT is required for reply_comment${NC}"
                exit 1
            fi
            reply_to_comment "$PR_ID" "$THREAD_ID" "$REPLY_CONTENT"
            exit $?
            ;;
        "fetch_liked_comments")
            # Need current user to filter liked comments
            get_current_user
            fetch_liked_comments "$PR_ID" "$CURRENT_USER_ID"
            exit $?
            ;;
        "read_replies")
            # Accept formats: (none) | THREAD_ID COMMENT_ID | COMMENT_ID | THREAD_ID:COMMENT_ID | URL with threadId & commentId
            local arg3="$3"; local arg4="$4"
            THREAD_ID=""; COMMENT_ID=""
            if [ -z "$arg3" ]; then
                read_all_replies_for_pr "$PR_ID"
                exit $?
            elif [ -n "$arg3" ] && [ -n "$arg4" ]; then
                THREAD_ID="$arg3"; COMMENT_ID="$arg4"
            elif [[ "$arg3" =~ ^[0-9]+:[0-9]+$ ]]; then
                THREAD_ID="${arg3%%:*}"; COMMENT_ID="${arg3##*:}"
            elif [[ "$arg3" == http*pullrequest* ]] && ([[ "$arg3" == *threadId=* ]] || [[ "$arg3" == *commentId=* ]]); then
                # Extract from URL query params
                THREAD_ID=$(echo "$arg3" | sed -n 's/.*[?&]threadId=\([0-9]*\).*/\1/p')
                COMMENT_ID=$(echo "$arg3" | sed -n 's/.*[?&]commentId=\([0-9]*\).*/\1/p')
            elif [[ "$arg3" =~ ^[0-9]+$ ]]; then
                COMMENT_ID="$arg3" # will auto-detect thread
            fi
            if [ -z "$COMMENT_ID" ] && [ -n "$THREAD_ID" ] && [ -n "$arg3" ] && [ -z "$arg4" ]; then
                # Case: user provided only thread id; not sufficient
                echo -e "${RED}❌ COMMENT_ID missing. Usage: read_replies <THREAD_ID> <COMMENT_ID> or read_replies <COMMENT_ID> or read_replies (no args)${NC}"
                exit 1
            fi
            read_replies_for_comment "$PR_ID" "$THREAD_ID" "$COMMENT_ID"
            exit $?
            ;;
        *)
            # For close/hide, optional manual user name as third arg
            if [ -n "$3" ]; then
                MANUAL_USER_NAME="$3"
                echo -e "${BLUE}👤 Using manually specified user: $MANUAL_USER_NAME${NC}"
            fi
            # Identify current user (or the specified one)
            get_current_user
            # Manage user comments
            manage_user_comments "$PR_ID" "$CURRENT_USER_ID" "$CURRENT_USER_NAME" "$ACTION"
            echo ""
            echo -e "${GREEN}🎉 Comment management process completed!${NC}"
            ;;
    esac
}

# Check if Python3 is available
if ! command -v python3 &> /dev/null; then
    echo -e "${RED}❌ Python3 is required but not installed${NC}"
    exit 1
fi

# Run main function with all arguments
main "$@"
