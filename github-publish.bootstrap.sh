

```bash
#!/usr/bin/env bash

# ==========================================================
# GITHUB PUBLISH BOOTSTRAP
# Reusable Git Repository Publisher
# Version: 1.0.0
# ==========================================================

APP="GITHUB PUBLISHER"
VERSION="1.0.0"

PROJECT_DIR="$(pwd)"
BRANCH="main"

GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
RESET='\033[0m'

info() {
    echo -e "${BLUE}[INFO]${RESET} $*"
}

success() {
    echo -e "${GREEN}[SUCCESS]${RESET} $*"
}

error() {
    echo -e "${RED}[ERROR]${RESET} $*" >&2
}

# ----------------------------------------------------------
# DEPENDENCY CHECK
# ----------------------------------------------------------

check_git() {

    if command -v git >/dev/null 2>&1; then
        success "Git is installed."
        return 0
    fi

    info "Installing Git..."

    if command -v apt-get >/dev/null 2>&1; then
        sudo apt-get update
        sudo apt-get install -y git

    elif command -v dnf >/dev/null 2>&1; then
        sudo dnf install -y git

    elif command -v yum >/dev/null 2>&1; then
        sudo yum install -y git

    elif command -v pacman >/dev/null 2>&1; then
        sudo pacman -Sy --needed --noconfirm git

    elif command -v zypper >/dev/null 2>&1; then
        sudo zypper --non-interactive install git

    elif command -v apk >/dev/null 2>&1; then
        sudo apk add git

    else
        error "Unsupported package manager."
        return 1
    fi

    command -v git >/dev/null 2>&1
}

# ----------------------------------------------------------
# GITHUB REMOTE INPUT
# ----------------------------------------------------------

get_remote() {

    if [ -n "$1" ]; then
        REMOTE="$1"
    elif command -v whiptail >/dev/null 2>&1; then
        REMOTE=$(whiptail \
            --title "$APP" \
            --inputbox "Enter your GitHub repository URL:" \
            12 75 \
            3>&1 1>&2 2>&3) || return 1
    else
        read -r -p "GitHub repository URL: " REMOTE
    fi

    if [[ ! "$REMOTE" =~ ^https://github\.com/[^/[:space:]]+/[^/[:space:]]+(\.git)?$ ]] &&
       [[ ! "$REMOTE" =~ ^git@github\.com:[^/[:space:]]+/[^/[:space:]]+(\.git)?$ ]]; then

        error "Invalid GitHub repository URL."
        return 1
    fi

    REMOTE="${REMOTE%.git}.git"
}

# ----------------------------------------------------------
# PROJECT FILES
# ----------------------------------------------------------

check_project() {

    if [ ! -f "$PROJECT_DIR/whiptail.bootstrap.sh" ]; then
        error "whiptail.bootstrap.sh not found."
        error "Run this script from your SSH project directory."
        return 1
    fi

    info "Project directory: $PROJECT_DIR"

    success "SSH project detected."
}

# ----------------------------------------------------------
# INITIALIZE REPOSITORY
# ----------------------------------------------------------

initialize_git() {

    if [ ! -d "$PROJECT_DIR/.git" ]; then
        git init || return 1
        success "Git repository initialized."
    else
        info "Existing Git repository detected."
    fi

    git branch -M "$BRANCH" || return 1

    success "Branch configured: $BRANCH"
}

# ----------------------------------------------------------
# STAGE FILES
# ----------------------------------------------------------

stage_files() {

    git add -- whiptail.bootstrap.sh || return 1

    for file in README.md LICENSE .gitignore; do
        if [ -f "$PROJECT_DIR/$file" ]; then
            git add -- "$file" || return 1
        fi
    done

    success "Project files staged."
}

# ----------------------------------------------------------
# COMMIT
# ----------------------------------------------------------

commit_changes() {

    if git diff --cached --quiet; then
        info "No new changes to commit."
        return 0
    fi

    local message

    if command -v whiptail >/dev/null 2>&1; then
        message=$(whiptail \
            --title "$APP" \
            --inputbox "Enter commit message:" \
            10 72 \
            "Update SSH Key Manager" \
            3>&1 1>&2 2>&3) || return 1
    else
        read -r -p "Commit message: " message
    fi

    if [ -z "$message" ]; then
        error "Commit message cannot be empty."
        return 1
    fi

    git commit -m "$message" || return 1

    success "Commit created."
}

# ----------------------------------------------------------
# CONFIGURE REMOTE
# ----------------------------------------------------------

configure_remote() {

    local current

    current=$(git remote get-url origin 2>/dev/null)

    if [ -n "$current" ]; then

        if [ "$current" != "$REMOTE" ]; then
            error "An existing origin points to another repository:"
            echo "$current"
            error "Refusing to replace it automatically."
            return 1
        fi

        success "GitHub remote already configured."

    else

        git remote add origin "$REMOTE" || return 1

        success "GitHub remote configured."
    fi
}

# ----------------------------------------------------------
# PUSH TO GITHUB
# ----------------------------------------------------------

publish() {

    info "Publishing project to GitHub..."

    git push -u origin "$BRANCH"

    if [ "$?" -ne 0 ]; then
        error "GitHub push failed."
        error "Check authentication, repository permissions and remote URL."
        return 1
    fi

    success "Project successfully published!"
}

# ----------------------------------------------------------
# MAIN
# ----------------------------------------------------------

main() {

    echo
    echo "=========================================="
    echo "       $APP v$VERSION"
    echo "=========================================="
    echo

    if [ "$EUID" -eq 0 ]; then
        error "Run as a normal user, not root."
        return 1
    fi

    check_git || return 1
    check_project || return 1
    get_remote "$1" || return 1

    echo
    echo "PROJECT: $PROJECT_DIR"
    echo "REMOTE:  $REMOTE"
    echo "BRANCH:  $BRANCH"
    echo

    if command -v whiptail >/dev/null 2>&1; then
        whiptail --title "$APP" \
            --yesno "Publish this project to GitHub?\n\n$REMOTE" \
            12 75 || return 0
    else
        read -r -p "Continue publishing? (y/n): " answer
        [[ "$answer" =~ ^[Yy]$ ]] || return 0
    fi

    initialize_git || return 1
    stage_files || return 1
    commit_changes || return 1
    configure_remote || return 1
    publish || return 1

    echo
    success "GITHUB PUBLISHING COMPLETED"
    echo "Repository: $REMOTE"
    echo "Branch: $BRANCH"
}

main "$@"
```
