#!/bin/bash
#=============================================================================
# TODO - Simple CLI Todo Manager
# Version: 1.0
# Description: A simple, robust command-line todo list manager with local 
#              file persistence, zero dependencies, and seamless portability.
#=============================================================================

set -o errexit   # Exit on error
set -o pipefail  # Exit on pipe failure
set -o nounset   # Exit on undefined variable

#-----------------------------------------------------------------------------
# Configuration & Defaults
#-----------------------------------------------------------------------------
TODOFILE="$HOME/.todolist"
CONFIGFILE="$HOME/.todocli.cfg"
SCRIPT_VERSION="1.0"

# Default configuration values (overridden by config file)
MAX_LENGTH=500
EDITOR="${EDITOR:-vim}"
COLORS="auto"
DATE_FORMAT="relative"
DEFAULT_VIEW="pending"
CONFIRM_OPERATIONS="true"
CONFIRM_CLEAR="true"
TRUNCATE_TEXT="true"

#-----------------------------------------------------------------------------
# Global Variables
#-----------------------------------------------------------------------------
USE_COLORS=0
GREEN=""
RED=""
YELLOW=""
RESET=""
NOW=0

#-----------------------------------------------------------------------------
# Utility Functions
#-----------------------------------------------------------------------------

# Print error message to stderr and exit with code 1
error() {
    echo -e "${RED}Error: $1${RESET}" >&2
    exit 1
}

# Print warning message to stderr
warn() {
    echo -e "${YELLOW}Warning: $1${RESET}" >&2
}

# Trim leading and trailing whitespace
trim() {
    local text="$1"
    text="${text#"${text%%[![:space:]]*}"}"
    text="${text%"${text##*[![:space:]]}"}"
    echo "$text"
}

#-----------------------------------------------------------------------------
# Initialization Functions
#-----------------------------------------------------------------------------

# Load configuration from file with validation
load_config() {
    # Config file doesn't exist, use defaults
    [ ! -f "$CONFIGFILE" ] && return 0
    
    # Parse config file manually (security: don't source)
    while IFS='=' read -r key value; do
        # Skip comments and empty lines
        [[ "$key" =~ ^[[:space:]]*# ]] && continue
        [[ -z "$key" ]] && continue
        
        # Trim whitespace
        key=$(trim "$key")
        value=$(trim "$value")
        
        # Validate and set each config option
        case "$key" in
            MAX_LENGTH)
                if [[ "$value" =~ ^[0-9]+$ ]] && [ "$value" -gt 0 ]; then
                    MAX_LENGTH="$value"
                else
                    warn "Invalid MAX_LENGTH in config, using default (500)"
                fi
                ;;
            EDITOR)
                [ -n "$value" ] && EDITOR="$value"
                ;;
            COLORS)
                if [[ "$value" =~ ^(auto|always|never)$ ]]; then
                    COLORS="$value"
                else
                    warn "Invalid COLORS in config, using default (auto)"
                fi
                ;;
            DATE_FORMAT)
                if [[ "$value" =~ ^(relative|absolute|none)$ ]]; then
                    DATE_FORMAT="$value"
                else
                    warn "Invalid DATE_FORMAT in config, using default (relative)"
                fi
                ;;
            DEFAULT_VIEW)
                if [[ "$value" =~ ^(pending|all)$ ]]; then
                    DEFAULT_VIEW="$value"
                else
                    warn "Invalid DEFAULT_VIEW in config, using default (pending)"
                fi
                ;;
            CONFIRM_OPERATIONS)
                if [[ "$value" =~ ^(true|false)$ ]]; then
                    CONFIRM_OPERATIONS="$value"
                else
                    warn "Invalid CONFIRM_OPERATIONS in config, using default (true)"
                fi
                ;;
            CONFIRM_CLEAR)
                if [[ "$value" =~ ^(true|false)$ ]]; then
                    CONFIRM_CLEAR="$value"
                else
                    warn "Invalid CONFIRM_CLEAR in config, using default (true)"
                fi
                ;;
            TRUNCATE_TEXT)
                if [[ "$value" =~ ^(true|false)$ ]]; then
                    TRUNCATE_TEXT="$value"
                else
                    warn "Invalid TRUNCATE_TEXT in config, using default (true)"
                fi
                ;;
            *)
                warn "Unknown config option: $key"
                ;;
        esac
    done < "$CONFIGFILE"
}

# Initialize color codes based on terminal capability
init_colors() {
    # Determine if we should use colors
    case "$COLORS" in
        always)
            USE_COLORS=1
            ;;
        never)
            USE_COLORS=0
            ;;
        auto)
            # Check if output is to terminal and supports colors
            if [ -t 1 ] && command -v tput &>/dev/null; then
                local colors=$(tput colors 2>/dev/null || echo 0)
                [ "$colors" -ge 8 ] && USE_COLORS=1
            fi
            ;;
    esac
    
    # Set color codes if enabled
    if [ "$USE_COLORS" -eq 1 ]; then
        GREEN=$(tput setaf 2 2>/dev/null || echo "")
        RED=$(tput setaf 1 2>/dev/null || echo "")
        YELLOW=$(tput setaf 3 2>/dev/null || echo "")
        RESET=$(tput sgr0 2>/dev/null || echo "")
    fi
}

# Initialize todo file if it doesn't exist
init_file() {
    if [ ! -f "$TODOFILE" ]; then
        touch "$TODOFILE" || error "Cannot create $TODOFILE"
        chmod 600 "$TODOFILE"
    else
        # Enforce permissions on existing file
        chmod 600 "$TODOFILE"
    fi
}

# Auto-fix corrupted data in todo file
autofix_file() {
    [ ! -f "$TODOFILE" ] && return 0
    [ ! -s "$TODOFILE" ] && return 0  # Empty file is OK
    
    local fixed=0
    local tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$tempfile"
    
    while IFS=$'\t' read -r status text timestamp; do
        # Skip completely empty lines
        [ -z "$status" ] && [ -z "$text" ] && continue
        
        # Validate status field
        if ! [[ "$status" =~ ^[01]$ ]]; then
            warn "Invalid status '$status', defaulting to 0 (pending)"
            status=0
            fixed=1
        fi
        
        # Validate timestamp
        if ! [[ "$timestamp" =~ ^[0-9]+$ ]]; then
            # Use current time if invalid
            timestamp=$(date +%s)
            fixed=1
        fi
        
        # Write corrected line
        echo -e "$status\t$text\t$timestamp"
    done < "$TODOFILE" > "$tempfile"
    
    # Replace original if fixes were made
    if [ "$fixed" -eq 1 ]; then
        mv "$tempfile" "$TODOFILE"
        warn "Auto-fixed corrupted data in $TODOFILE"
    else
        rm -f "$tempfile"
    fi
}

#-----------------------------------------------------------------------------
# File Operations
#-----------------------------------------------------------------------------

# Count pending tasks
count_pending() {
    [ ! -f "$TODOFILE" ] && echo 0 && return
    local count=$(grep -c "^0$(printf '\t')" "$TODOFILE" 2>/dev/null || true)
    echo "${count:-0}"
}

# Count completed tasks
count_completed() {
    [ ! -f "$TODOFILE" ] && echo 0 && return
    local count=$(grep -c "^1$(printf '\t')" "$TODOFILE" 2>/dev/null || true)
    echo "${count:-0}"
}

# Get task text by pending index (1-based)
get_task_by_index() {
    local target_index="$1"
    local current_index=0
    
    while IFS=$'\t' read -r status text timestamp; do
        if [ "$status" -eq 0 ]; then
            current_index=$((current_index + 1))
            if [ "$current_index" -eq "$target_index" ]; then
                echo "$text"
                return 0
            fi
        fi
    done < "$TODOFILE"
    
    return 1
}

# Validate and sanitize task text
validate_text() {
    local text="$1"
    
    # Trim whitespace
    text=$(trim "$text")
    
    # Replace tabs with spaces
    text="${text//$'\t'/ }"
    
    # Replace newlines with spaces (warn if found)
    if [[ "$text" =~ $'\n' ]]; then
        warn "Newlines replaced with spaces"
        text="${text//$'\n'/ }"
    fi
    
    # Truncate if too long
    if [ ${#text} -gt "$MAX_LENGTH" ]; then
        warn "Task text truncated to $MAX_LENGTH characters"
        text="${text:0:$MAX_LENGTH}"
    fi
    
    echo "$text"
}

#-----------------------------------------------------------------------------
# Time Formatting
#-----------------------------------------------------------------------------

# Format timestamp as relative time
format_time() {
    local timestamp=$1
    local diff=$((NOW - timestamp))
    
    case "$DATE_FORMAT" in
        none)
            echo ""
            ;;
        absolute)
            date -d "@$timestamp" "+%Y-%m-%d %H:%M" 2>/dev/null || echo ""
            ;;
        relative)
            if [ "$diff" -lt 60 ]; then
                echo "just now"
            elif [ "$diff" -lt 3600 ]; then
                echo "$((diff / 60))m ago"
            elif [ "$diff" -lt 86400 ]; then
                echo "$((diff / 3600))h ago"
            elif [ "$diff" -lt 604800 ]; then
                echo "$((diff / 86400))d ago"
            elif [ "$diff" -lt 2592000 ]; then
                echo "$((diff / 604800))w ago"
            elif [ "$diff" -lt 31536000 ]; then
                echo "$((diff / 2592000))mo ago"
            else
                echo "$((diff / 31536000))y ago"
            fi
            ;;
    esac
}

#-----------------------------------------------------------------------------
# Display Functions
#-----------------------------------------------------------------------------

# Show list of tasks
show_list() {
    local show_all="$1"
    local pending_count=$(count_pending)
    local completed_count=$(count_completed)
    
    # Handle empty list
    if [ "$pending_count" -eq 0 ] && [ "$completed_count" -eq 0 ]; then
        echo "No tasks"
        return 0
    fi
    
    if [ "$show_all" != "all" ] && [ "$pending_count" -eq 0 ]; then
        echo "No pending tasks"
        return 0
    fi
    
    # Get terminal width for formatting
    local term_width=$(tput cols 2>/dev/null || echo 80)
    local time_width=10
    local index_width=3
    local check_width=5
    local text_width=$((term_width - index_width - check_width - time_width - 2))
    
    [ "$text_width" -lt 20 ] && text_width=20
    
    # Display tasks
    local current_index=0
    
    while IFS=$'\t' read -r status text timestamp; do
        local time_str=""
        [ "$DATE_FORMAT" != "none" ] && time_str=$(format_time "$timestamp")
        
        if [ "$status" -eq 0 ]; then
            # Pending task - show with index
            current_index=$((current_index + 1))
            local check="[ ]"
            
            # Truncate text if needed
            if [ "$TRUNCATE_TEXT" = "true" ] && [ ${#text} -gt "$text_width" ]; then
                text="${text:0:$((text_width - 3))}..."
            fi
            
            printf "%2d. %s %-${text_width}s %10s\n" "$current_index" "$check" "$text" "$time_str"
        elif [ "$show_all" = "all" ]; then
            # Completed task - show without index
            local check="${GREEN}[✓]${RESET}"
            
            # Truncate text if needed
            if [ "$TRUNCATE_TEXT" = "true" ] && [ ${#text} -gt "$text_width" ]; then
                text="${text:0:$((text_width - 3))}..."
            fi
            
            # Add "completed" prefix to time
            [ -n "$time_str" ] && time_str="done $time_str"
            
            printf "   %s %-${text_width}s %10s\n" "$check" "$text" "$time_str"
        fi
    done < "$TODOFILE"
    
    # Show summary
    echo ""
    if [ "$show_all" = "all" ]; then
        echo "$completed_count completed, $pending_count pending ($((completed_count + pending_count)) total)"
    else
        local task_word="task"
        [ "$pending_count" -ne 1 ] && task_word="tasks"
        echo "$pending_count pending $task_word"
    fi
}

# Show help
show_help() {
    cat << 'EOF'
Usage: todo [command] [arguments]

Commands:
  todo                   Show pending tasks (default)
  todo add <text>        Add new task
  todo list              Show pending tasks
  todo list --all        Show all tasks (pending + completed)
  todo done <index>      Mark task as completed
  todo delete <index>    Remove task permanently
  todo edit <index>      Edit task in $EDITOR
  todo clear             Remove all completed tasks
  todo help              Show this help

Examples:
  todo add "Buy milk"
  todo done 2
  todo edit 1
  todo list --all

Configuration:
  Edit ~/.todocli.cfg to customize behavior
  Available options:
    MAX_LENGTH          - Maximum task text length (default: 500)
    EDITOR              - Editor for 'edit' command (default: vim)
    COLORS              - Enable colors: auto|always|never (default: auto)
    DATE_FORMAT         - Timestamp format: relative|absolute|none (default: relative)
    DEFAULT_VIEW        - Default list view: pending|all (default: pending)
    CONFIRM_OPERATIONS  - Confirm done/delete: true|false (default: true)
    CONFIRM_CLEAR       - Confirm clear: true|false (default: true)
    TRUNCATE_TEXT       - Truncate in list: true|false (default: true)

Data stored in: ~/.todolist
Config stored in: ~/.todocli.cfg
EOF
}

#-----------------------------------------------------------------------------
# Command Implementations
#-----------------------------------------------------------------------------

# Add new task
cmd_add() {
    local text="$*"
    
    # Check empty
    if [ -z "$text" ]; then
        error "Task text cannot be empty\nUsage: todo add <text>\nExample: todo add \"Buy milk\""
    fi
    
    # Validate and sanitize
    text=$(validate_text "$text")
    
    # Add to file with atomic write
    local timestamp=$(date +%s)
    local tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$tempfile"
    
    # Copy existing content and append new task
    [ -f "$TODOFILE" ] && cat "$TODOFILE" > "$tempfile"
    echo -e "0\t$text\t$timestamp" >> "$tempfile"
    
    # Atomic move
    mv "$tempfile" "$TODOFILE" || {
        rm -f "$tempfile"
        error "Failed to add task"
    }
    
    # Show confirmation with index
    local index=$(count_pending)
    echo "Added task $index"
}

# List tasks
cmd_list() {
    local show_all=""
    [ "${1:-}" = "--all" ] && show_all="all"
    
    show_list "$show_all"
}

# Mark task as completed
cmd_done() {
    local target_index="$1"
    
    # Validate input
    if [ -z "$target_index" ]; then
        error "Usage: todo done <index>\nExample: todo done 1"
    fi
    
    if ! [[ "$target_index" =~ ^[0-9]+$ ]]; then
        error "Invalid index: $target_index\nIndex must be a number."
    fi
    
    # Count pending
    local pending_count=$(count_pending)
    
    if [ "$pending_count" -eq 0 ]; then
        error "No pending tasks"
    fi
    
    if [ "$target_index" -lt 1 ] || [ "$target_index" -gt "$pending_count" ]; then
        error "Invalid index $target_index. You have $pending_count pending task(s)."
    fi
    
    # Get task text for confirmation
    local task_text=$(get_task_by_index "$target_index")
    
    # Confirm if enabled
    if [ "$CONFIRM_OPERATIONS" = "true" ]; then
        echo -n "Mark as complete: \"$task_text\"? (y/N): "
        read -r response
        if [[ ! "$response" =~ ^[Yy]$ ]]; then
            echo "Cancelled"
            return 0
        fi
    fi
    
    # Mark complete with atomic write
    local current_index=0
    local tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$tempfile"
    
    # Check file timestamp before
    local timestamp_before=$(stat -c %Y "$TODOFILE" 2>/dev/null || echo 0)
    
    while IFS=$'\t' read -r status text timestamp; do
        if [ "$status" -eq 0 ]; then
            current_index=$((current_index + 1))
            if [ "$current_index" -eq "$target_index" ]; then
                status=1  # Mark complete
            fi
        fi
        echo -e "$status\t$text\t$timestamp"
    done < "$TODOFILE" > "$tempfile"
    
    # Check file timestamp after
    local timestamp_after=$(stat -c %Y "$TODOFILE" 2>/dev/null || echo 0)
    
    if [ "$timestamp_before" != "0" ] && [ "$timestamp_before" != "$timestamp_after" ]; then
        rm -f "$tempfile"
        error "File was modified during operation. Please try again."
    fi
    
    # Atomic move
    mv "$tempfile" "$TODOFILE" || {
        rm -f "$tempfile"
        error "Failed to update tasks"
    }
    
    echo "Task completed"
}

# Delete task
cmd_delete() {
    local target_index="$1"
    
    # Validate input
    if [ -z "$target_index" ]; then
        error "Usage: todo delete <index>\nExample: todo delete 1"
    fi
    
    if ! [[ "$target_index" =~ ^[0-9]+$ ]]; then
        error "Invalid index: $target_index\nIndex must be a number."
    fi
    
    # Count pending
    local pending_count=$(count_pending)
    
    if [ "$pending_count" -eq 0 ]; then
        error "No pending tasks"
    fi
    
    if [ "$target_index" -lt 1 ] || [ "$target_index" -gt "$pending_count" ]; then
        error "Invalid index $target_index. You have $pending_count pending task(s)."
    fi
    
    # Get task text for confirmation
    local task_text=$(get_task_by_index "$target_index")
    
    # Confirm if enabled
    if [ "$CONFIRM_OPERATIONS" = "true" ]; then
        echo -n "Delete: \"$task_text\"? (y/N): "
        read -r response
        if [[ ! "$response" =~ ^[Yy]$ ]]; then
            echo "Cancelled"
            return 0
        fi
    fi
    
    # Delete with atomic write
    local current_index=0
    local tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$tempfile"
    
    # Check file timestamp before
    local timestamp_before=$(stat -c %Y "$TODOFILE" 2>/dev/null || echo 0)
    
    while IFS=$'\t' read -r status text timestamp; do
        if [ "$status" -eq 0 ]; then
            current_index=$((current_index + 1))
            # Skip the task to delete
            [ "$current_index" -eq "$target_index" ] && continue
        fi
        echo -e "$status\t$text\t$timestamp"
    done < "$TODOFILE" > "$tempfile"
    
    # Check file timestamp after
    local timestamp_after=$(stat -c %Y "$TODOFILE" 2>/dev/null || echo 0)
    
    if [ "$timestamp_before" != "0" ] && [ "$timestamp_before" != "$timestamp_after" ]; then
        rm -f "$tempfile"
        error "File was modified during operation. Please try again."
    fi
    
    # Atomic move
    mv "$tempfile" "$TODOFILE" || {
        rm -f "$tempfile"
        error "Failed to delete task"
    }
    
    echo "Task deleted"
}

# Edit task
cmd_edit() {
    local target_index="$1"
    
    # Validate input
    if [ -z "$target_index" ]; then
        error "Usage: todo edit <index>\nExample: todo edit 1"
    fi
    
    if ! [[ "$target_index" =~ ^[0-9]+$ ]]; then
        error "Invalid index: $target_index\nIndex must be a number."
    fi
    
    # Count pending
    local pending_count=$(count_pending)
    
    if [ "$pending_count" -eq 0 ]; then
        error "No pending tasks"
    fi
    
    if [ "$target_index" -lt 1 ] || [ "$target_index" -gt "$pending_count" ]; then
        error "Invalid index $target_index. You have $pending_count pending task(s)."
    fi
    
    # Get current task text
    local task_text=$(get_task_by_index "$target_index")
    
    # Show preview
    echo "Editing: \"$task_text\""
    
    # Determine editor
    local editor_cmd="$EDITOR"
    local editor_name="${editor_cmd%% *}"
    
    if ! command -v "$editor_name" &>/dev/null; then
        if command -v vim &>/dev/null; then
            editor_cmd="vim"
        else
            error "Editor not found. Set EDITOR in ~/.todocli.cfg or install vim."
        fi
    fi
    
    # Create secure temp file
    local edit_tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$edit_tempfile"
    echo "$task_text" > "$edit_tempfile"
    
    # Open editor
    $editor_cmd "$edit_tempfile"
    local exit_code=$?
    
    # Check editor exit code
    if [ $exit_code -ne 0 ]; then
        rm -f "$edit_tempfile"
        error "Editor exited with error"
    fi
    
    # Read edited text
    local new_text=$(cat "$edit_tempfile")
    rm -f "$edit_tempfile"
    
    # Validate new text
    new_text=$(trim "$new_text")
    
    if [ -z "$new_text" ]; then
        error "Task text cannot be empty. Task not updated."
    fi
    
    # Check if changed
    if [ "$new_text" = "$task_text" ]; then
        echo "No changes made"
        return 0
    fi
    
    # Validate and sanitize
    new_text=$(validate_text "$new_text")
    
    # Update in file (keeping original timestamp)
    local current_index=0
    local file_tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$file_tempfile"
    
    while IFS=$'\t' read -r status text timestamp; do
        if [ "$status" -eq 0 ]; then
            current_index=$((current_index + 1))
            if [ "$current_index" -eq "$target_index" ]; then
                text="$new_text"  # Update text, keep timestamp
            fi
        fi
        echo -e "$status\t$text\t$timestamp"
    done < "$TODOFILE" > "$file_tempfile"
    
    # Atomic move
    mv "$file_tempfile" "$TODOFILE" || {
        rm -f "$file_tempfile"
        error "Failed to update task"
    }
    
    echo "Task updated"
}

# Clear all completed tasks
cmd_clear() {
    # Count completed
    local initial_count=$(count_completed)
    
    if [ "$initial_count" -eq 0 ]; then
        echo "No completed tasks to clear"
        return 0
    fi
    
    # Confirm if enabled
    if [ "$CONFIRM_CLEAR" = "true" ]; then
        local task_word="task"
        [ "$initial_count" -ne 1 ] && task_word="tasks"
        echo -n "Remove $initial_count completed $task_word? (y/N): "
        read -r response
        if [[ ! "$response" =~ ^[Yy]$ ]]; then
            return 0
        fi
    fi
    
    # Recount after confirmation
    local final_count=$(count_completed)
    
    if [ "$final_count" -ne "$initial_count" ]; then
        warn "Count changed (now $final_count completed), removing all"
    fi
    
    if [ "$final_count" -eq 0 ]; then
        echo "No completed tasks to clear"
        return 0
    fi
    
    # Remove all completed tasks
    local tempfile=$(mktemp) || error "Cannot create temp file"
    chmod 600 "$tempfile"
    
    grep -v "^1$(printf '\t')" "$TODOFILE" > "$tempfile" || true
    
    # Atomic move
    mv "$tempfile" "$TODOFILE" || {
        rm -f "$tempfile"
        error "Failed to clear tasks"
    }
    
    local task_word="task"
    [ "$final_count" -ne 1 ] && task_word="tasks"
    echo "$final_count $task_word cleared"
}

#-----------------------------------------------------------------------------
# Main Entry Point
#-----------------------------------------------------------------------------

main() {
    # Load configuration
    load_config
    
    # Initialize colors
    init_colors
    
    # Initialize data file
    init_file
    
    # Auto-fix any corrupted data
    autofix_file
    
    # Calculate current time once for all time formatting
    NOW=$(date +%s)
    
    # Parse command
    local cmd="${1:-}"
    
    case "$cmd" in
        "")
            # No command - use DEFAULT_VIEW
            [ "$DEFAULT_VIEW" = "all" ] && cmd_list --all || cmd_list
            ;;
        list)
            cmd_list "${2:-}"
            ;;
        add)
            shift
            cmd_add "$@"
            ;;
        done)
            cmd_done "${2:-}"
            ;;
        delete)
            cmd_delete "${2:-}"
            ;;
        edit)
            cmd_edit "${2:-}"
            ;;
        clear)
            cmd_clear
            ;;
        help|--help|-h)
            show_help
            ;;
        *)
            error "Unknown command: $cmd\nUse 'todo help' for usage."
            ;;
    esac
}

# Execute main with all arguments
main "$@"
