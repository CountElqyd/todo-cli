# TODO - Simple CLI Todo Manager

A simple, robust command-line todo list manager with local file persistence, zero dependencies, and seamless portability.

## Features

- **Pure bash** - No dependencies, works on any Linux system
- **Local storage** - Tasks stored in `~/.todolist`
- **Simple commands** - Intuitive CLI interface
- **Portable** - Easy to manage with dotfiles (chezmoi)
- **Configurable** - Optional config file for customization
- **Safe** - Atomic writes, confirmations for destructive operations
- **Smart** - Relative timestamps, color output, text truncation

## Installation

### Manual Installation

```bash
# Copy the script to your local bin directory
cp todo.sh ~/.local/bin/todo
chmod +x ~/.local/bin/todo

# Ensure ~/.local/bin is in your PATH (add to ~/.bashrc or ~/.zshrc if needed)
export PATH="$HOME/.local/bin:$PATH"

# (Optional) Copy example config
cp todocli.cfg.example ~/.todocli.cfg
```

### Installation with Chezmoi

```bash
# Add to chezmoi
chezmoi add ~/.local/bin/todo

# The data file (~/.todolist) should NOT be managed by chezmoi
# Add it to .chezmoiignore if needed
```

## Usage

### Basic Commands

```bash
# Add a new task
todo add "Buy milk"

# List pending tasks (default view)
todo
todo list

# List all tasks (pending + completed)
todo list --all

# Mark task as complete (by index)
todo done 1

# Delete a task (by index)
todo delete 2

# Edit a task (by index)
todo edit 1

# Clear all completed tasks
todo clear

# Show help
todo help
```

### Examples

```bash
$ todo add "Buy groceries"
Added task 1

$ todo add "Call dentist"
Added task 2

$ todo
 1. [ ] Buy groceries                                                   just now
 2. [ ] Call dentist                                                    just now

2 pending tasks

$ todo done 1
Mark as complete: "Buy groceries"? (y/N): y
Task completed

$ todo list --all
   [✓] Buy groceries                                              done just now
 1. [ ] Call dentist                                                    1m ago

1 completed, 1 pending (2 total)

$ todo clear
Remove 1 completed task? (y/N): y
1 task cleared
```

## Configuration

Create an optional config file at `~/.todocli.cfg` to customize behavior:

```bash
# Copy the example config
cp todocli.cfg.example ~/.todocli.cfg

# Edit as needed
vim ~/.todocli.cfg
```

### Available Options

- `MAX_LENGTH` - Maximum task text length (default: 500)
- `EDITOR` - Text editor for edit command (default: vim)
- `COLORS` - Color output: auto, always, never (default: auto)
- `DATE_FORMAT` - Timestamp format: relative, absolute, none (default: relative)
- `DEFAULT_VIEW` - Default view: pending, all (default: pending)
- `CONFIRM_OPERATIONS` - Confirm done/delete: true, false (default: true)
- `CONFIRM_CLEAR` - Confirm clear: true, false (default: true)
- `TRUNCATE_TEXT` - Truncate long text: true, false (default: true)

## File Locations

- **Script**: `~/.local/bin/todo`
- **Data file**: `~/.todolist` (600 permissions, NOT in chezmoi)
- **Config file**: `~/.todocli.cfg` (optional)

## Design Notes

### Task Indexing

Tasks use **display indices** (ephemeral positions in the list):
- Pending tasks are numbered 1, 2, 3... based on current position
- Completed tasks are shown without numbers in `--all` view
- Commands operate on pending tasks only using display indices

### Data Format

Tasks are stored in `~/.todolist` as tab-delimited text:

```
status[TAB]text[TAB]timestamp
0	Buy milk	1709373600
1	Call dentist	1709373700
```

- Status: 0 = pending, 1 = completed
- Text: Task description (tabs/newlines replaced with spaces)
- Timestamp: Unix timestamp

### Security

- Manual config parsing (no `source` command to prevent code injection)
- File permissions: 600 (owner read/write only)
- Atomic writes with temp files
- Input sanitization (tabs, newlines, length limits)

## Requirements

- Bash 4.0+
- Linux (uses `stat`, `tput`, `mktemp`)
- Standard utilities: `grep`, `date`, `mv`, `chmod`

## License

MIT License - Feel free to use, modify, and distribute.

## Contributing

This is a simple personal tool, but improvements are welcome:
- Bug fixes
- Performance improvements
- Better error messages
- Additional safety checks

## Version

Current version: 1.0
