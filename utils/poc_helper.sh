#!/bin/bash

# =============================================================================
# POC Helper Script for PR Review Testing
# =============================================================================
# This script helps with POC testing by providing easy access to both
# creating PR reviews and cleaning up comments
# =============================================================================

# Color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m'

show_menu() {
    echo -e "${CYAN}🧪 POC Testing Helper${NC}"
    echo -e "${CYAN}=====================${NC}"
    echo ""
    echo "Choose an action:"
    echo "   [1] Create/Review PR with comments (pr-manager.sh)"
    echo "   [2] Remove all my comments from PR (remove_pr_comments.sh)"
    echo "   [3] Show help for comment removal"
    echo "   [4] Exit"
    echo ""
}

main() {
    while true; do
        show_menu
        printf "Select option [1-4]: "
        read -r choice

        case $choice in
            1)
                echo -e "${GREEN}🚀 Launching PR Manager...${NC}"
                echo ""
                ./pr-manager_file_type_based.sh
                ;;
            2)
                echo -e "${YELLOW}🗑️  Launching Comment Removal Tool...${NC}"
                echo ""
                printf "Enter PR ID to clean up: "
                read -r pr_id
                if [ -n "$pr_id" ]; then
                    ./remove_pr_comments.sh "$pr_id"
                else
                    echo -e "${RED}❌ PR ID is required${NC}"
                fi
                ;;
            3)
                echo -e "${BLUE}📖 Comment Removal Help${NC}"
                echo ""
                ./remove_pr_comments.sh --help
                ;;
            4)
                echo -e "${GREEN}👋 Goodbye!${NC}"
                exit 0
                ;;
            *)
                echo -e "${RED}❌ Invalid option. Please choose 1-4.${NC}"
                ;;
        esac

        echo ""
        echo -e "${YELLOW}Press Enter to continue...${NC}"
        read -r
        clear
    done
}

# Check if required scripts exist
if [ ! -f "pr-manager.sh" ]; then
    echo -e "${RED}❌ pr-manager.sh not found in current directory${NC}"
    exit 1
fi

if [ ! -f "remove_pr_comments.sh" ]; then
    echo -e "${RED}❌ remove_pr_comments.sh not found in current directory${NC}"
    exit 1
fi

# Make sure scripts are executable
chmod +x pr-manager_file_type_based.sh remove_pr_comments.sh

clear
main
