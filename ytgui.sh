#!/usr/bin/env bash

# ==============================================================================
# YOUTUBE PLAYLIST GUI
# PRODUCTION BOOTSTRAP + GUI
#
# Project directory:
#     ~/Videos/ytgui/
#
# Runtime requirements:
#     - Ubuntu / Debian / RHEL / Rocky / AlmaLinux / Fedora
#     - MP4 output
#     - playlists.txt created automatically
#     - fzf playlist selector
#     - dialog GUI
#     - yt-dlp isolated in Python virtual environment
#     - FFmpeg required for MP4 merging
#     - sudo ONLY for Stage 0 system package installation
#     - Stage 1 and Stage 2 run as the normal user
#     - No set -e
#     - No exit
#     - No quit
#     - No close
#     - No stop
#     - No terminal-closing prompt
#     - Errors remain visible
#     - Application remains running after errors
#
# ==============================================================================


# ==============================================================================
# REAL USER DETECTION
# ==============================================================================

if [ -n "${SUDO_USER}" ] && [ "${SUDO_USER}" != "root" ]; then
    APP_USER="${SUDO_USER}"
else
    APP_USER="$(id -un)"
fi

APP_HOME="$(getent passwd "${APP_USER}" 2>/dev/null | cut -d: -f6)"

if [ -z "${APP_HOME}" ]; then
    APP_HOME="${HOME}"
fi

PROJECT_DIR="${APP_HOME}/Videos/ytgui"

PLAYLIST_FILE="${PROJECT_DIR}/playlists.txt"
DOWNLOAD_ROOT="${PROJECT_DIR}/downloads"
ARCHIVE_ROOT="${PROJECT_DIR}/archive"
LOG_ROOT="${PROJECT_DIR}/logs"
STATUS_ROOT="${PROJECT_DIR}/status"

ARCHIVE_FILE="${ARCHIVE_ROOT}/download-archive.txt"
STATUS_FILE="${STATUS_ROOT}/playlist-status.log"
BOOTSTRAP_LOG="${PROJECT_DIR}/bootstrap.log"

GUI_SCRIPT="${PROJECT_DIR}/youtube-playlist-gui.sh"

VENV_DIR="${PROJECT_DIR}/venv"
VENV_PYTHON="${VENV_DIR}/bin/python3"
VENV_PIP="${VENV_DIR}/bin/pip"
VENV_YTDLP="${VENV_DIR}/bin/yt-dlp"
VENV_FFMPEG="${VENV_DIR}/bin/ffmpeg"

OS_ID=""
OS_NAME=""
PACKAGE_FAMILY=""

BOOTSTRAP_RESULT=0
GUI_RESULT=0


# ==============================================================================
# PLAYLIST DATABASE
# ==============================================================================

PLAYLISTS=(
    "https://www.youtube.com/playlist?list=PLO84265FarvQHxzYSuDHoSIbpKWW4ylaH"
    "https://www.youtube.com/playlist?list=PLOVadUHX1B-K-m2cd1z5dnFhZQR2Jgi0p"
    "https://www.youtube.com/playlist?list=PLj-XwlBwHymuJmyTOfvm01QekfnMVU2Ek"
    "https://www.youtube.com/playlist?list=PL53lm7HBDVQLuY8c05pgghZ7eDrNmKAWy"
    "https://www.youtube.com/playlist?list=PL_Q_wUlpyuKzoMWReFgq8Q9huKQRe809y"
    "https://www.youtube.com/playlist?list=PL19B52038CB725B23"
    "https://www.youtube.com/playlist?list=PLPc9XvY8wyBgwzi1SfT9gvOWDDJ-kpueR"
    "https://www.youtube.com/playlist?list=PLuD7WoUSJTWFYezvgklu7P6oNaoab6oMW"
    "https://www.youtube.com/playlist?list=PLK5kchbwWz-B_miNCnoIwTwR3sNulSocc"
)


# ==============================================================================
# LOGGING
# ==============================================================================

log()
{
    local message="$1"

    printf '[%s] %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" \
        "${message}"

    if [ -d "${PROJECT_DIR}" ]; then
        printf '[%s] %s\n' \
            "$(date '+%Y-%m-%d %H:%M:%S')" \
            "${message}" >> "${BOOTSTRAP_LOG}" 2>/dev/null
    fi

    return 0
}


# ==============================================================================
# ERROR REPORT
# ==============================================================================

show_error()
{
    local message="$1"

    echo
    echo "======================================================================"
    echo "ERROR"
    echo "======================================================================"
    echo
    echo "${message}"
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "Bootstrap log:"
    echo "  ${BOOTSTRAP_LOG}"
    echo
    echo "The process remains running."
    echo "======================================================================"
    echo

    if [ -d "${PROJECT_DIR}" ]; then
        {
            echo
            echo "======================================================================"
            echo "ERROR"
            echo "======================================================================"
            echo "${message}"
        } >> "${BOOTSTRAP_LOG}" 2>/dev/null
    fi

    return 0
}


# ==============================================================================
# TERMINAL RESTORATION
# ==============================================================================

restore_terminal()
{
    stty sane 2>/dev/null
    printf '\033[0m'
    clear 2>/dev/null

    return 0
}


# ==============================================================================
# VERIFY USER
# ==============================================================================

validate_application_user()
{
    if [ "${APP_USER}" = "root" ]; then

        show_error \
"Unable to determine a normal desktop user.

Run the bootstrap from the normal user account:

    ./bootstrap.sh

The bootstrap itself will request sudo for Stage 0."

        return 1
    fi

    if [ -z "${APP_HOME}" ]; then

        show_error \
"Unable to determine the home directory for:

${APP_USER}"

        return 1
    fi

    log "Application user: ${APP_USER}"
    log "Application home: ${APP_HOME}"

    return 0
}


# ==============================================================================
# CREATE PROJECT
# ==============================================================================

create_project()
{
    mkdir -p \
        "${PROJECT_DIR}" \
        "${DOWNLOAD_ROOT}" \
        "${ARCHIVE_ROOT}" \
        "${LOG_ROOT}" \
        "${STATUS_ROOT}"

    if [ "$?" -ne 0 ]; then

        show_error \
"Unable to create project directory:

${PROJECT_DIR}"

        return 1
    fi

    touch \
        "${PLAYLIST_FILE}" \
        "${ARCHIVE_FILE}" \
        "${STATUS_FILE}" \
        "${BOOTSTRAP_LOG}"

    if [ "$?" -ne 0 ]; then

        show_error \
"Unable to initialize project files."

        return 1
    fi

    log "Project initialized."

    return 0
}


# ==============================================================================
# INITIAL PLAYLIST DATABASE
# ==============================================================================

create_playlist_file()
{
    local playlist

    for playlist in "${PLAYLISTS[@]}"; do

        if grep -Fqx "${playlist}" "${PLAYLIST_FILE}" 2>/dev/null; then
            continue
        fi

        printf '%s\n' "${playlist}" >> "${PLAYLIST_FILE}"

        if [ "$?" -ne 0 ]; then

            show_error \
"Unable to write playlist:

${playlist}"

            return 1
        fi

    done

    log "playlists.txt initialized."

    return 0
}


# ==============================================================================
# OPERATING SYSTEM DETECTION
# ==============================================================================

detect_os()
{
    if [ ! -r /etc/os-release ]; then

        show_error \
"Cannot read /etc/os-release."

        return 1
    fi

    . /etc/os-release

    OS_ID="${ID}"
    OS_NAME="${PRETTY_NAME}"

    case "${OS_ID}" in

        ubuntu|debian)
            PACKAGE_FAMILY="debian"
            ;;

        rhel|rocky|almalinux|fedora)
            PACKAGE_FAMILY="rhel"
            ;;

        *)
            show_error \
"Unsupported operating system:

${OS_NAME}

Supported:
Ubuntu
Debian
RHEL
Rocky Linux
AlmaLinux
Fedora"

            return 1
            ;;

    esac

    log "Operating system: ${OS_NAME}"

    return 0
}


# ==============================================================================
# STAGE 0 — SUDO AUTHENTICATION
# ==============================================================================
#
# sudo is permitted only for system package installation.
#
# ==============================================================================

stage0_sudo()
{
    echo
    echo "======================================================================"
    echo "STAGE 0 — SYSTEM PACKAGE INSTALLATION"
    echo "======================================================================"
    echo
    echo "Application user:"
    echo "  ${APP_USER}"
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "sudo is used ONLY for operating-system packages."
    echo
    echo "After Stage 0, application operations run as:"
    echo "  ${APP_USER}"
    echo
    echo "======================================================================"
    echo

    if [ "$(id -u)" -eq 0 ]; then

        log "Bootstrap is currently running as root."

    else

        if ! command -v sudo >/dev/null 2>&1; then

            show_error \
"sudo is not installed.

Stage 0 requires sudo."

            return 1
        fi

        sudo -v

        if [ "$?" -ne 0 ]; then

            show_error \
"sudo authentication failed.

No system packages were installed."

            return 1
        fi

    fi

    return 0
}


# ==============================================================================
# PRIVILEGED STAGE 0 COMMAND
# ==============================================================================

stage0_privileged()
{
    if [ "$(id -u)" -eq 0 ]; then

        "$@"

        return $?

    fi

    sudo "$@"

    return $?
}


# ==============================================================================
# UBUNTU / DEBIAN PACKAGES
# ==============================================================================

install_debian_packages()
{
    log "Updating APT."

    stage0_privileged apt-get update \
        >> "${BOOTSTRAP_LOG}" 2>&1

    if [ "$?" -ne 0 ]; then

        show_error \
"apt-get update failed.

See:

${BOOTSTRAP_LOG}"

        return 1
    fi


    log "Installing Ubuntu/Debian dependencies."

    stage0_privileged apt-get install -y \
        bash \
        ca-certificates \
        curl \
        dialog \
        ffmpeg \
        fzf \
        python3 \
        python3-pip \
        python3-venv \
        python3-dev \
        >> "${BOOTSTRAP_LOG}" 2>&1

    if [ "$?" -ne 0 ]; then

        show_error \
"Ubuntu/Debian dependency installation failed.

See:

${BOOTSTRAP_LOG}"

        return 1
    fi

    return 0
}


# ==============================================================================
# RHEL / FEDORA PACKAGES
# ==============================================================================

install_rhel_packages()
{
    log "Installing RHEL-family dependencies."

    stage0_privileged dnf install -y \
        bash \
        ca-certificates \
        curl \
        dialog \
        ffmpeg \
        python3 \
        python3-pip \
        python3-devel \
        >> "${BOOTSTRAP_LOG}" 2>&1

    if [ "$?" -ne 0 ]; then

        show_error \
"RHEL dependency installation failed.

See:

${BOOTSTRAP_LOG}"

        return 1
    fi


    if command -v fzf >/dev/null 2>&1; then

        log "fzf already installed."

    else

        if [ "${OS_ID}" != "fedora" ]; then

            stage0_privileged dnf install -y epel-release \
                >> "${BOOTSTRAP_LOG}" 2>&1

        fi

        stage0_privileged dnf install -y fzf \
            >> "${BOOTSTRAP_LOG}" 2>&1

    fi


    if ! command -v fzf >/dev/null 2>&1; then

        show_error \
"fzf could not be installed.

RHEL-family repositories do not currently provide a usable fzf package."

        return 1
    fi


    return 0
}


# ==============================================================================
# SYSTEM PACKAGE DISPATCH
# ==============================================================================

install_system_packages()
{
    case "${PACKAGE_FAMILY}" in

        debian)
            install_debian_packages
            return $?
            ;;

        rhel)
            install_rhel_packages
            return $?
            ;;

        *)
            show_error \
"Unknown package family:

${PACKAGE_FAMILY}"

            return 1
            ;;

    esac
}


# ==============================================================================
# VERIFY SYSTEM COMMANDS
# ==============================================================================

verify_system_commands()
{
    local missing=""

    command -v dialog >/dev/null 2>&1 || missing="${missing}
dialog"

    command -v fzf >/dev/null 2>&1 || missing="${missing}
fzf"

    command -v python3 >/dev/null 2>&1 || missing="${missing}
python3"

    command -v ffmpeg >/dev/null 2>&1 || missing="${missing}
ffmpeg"

    if [ -n "${missing}" ]; then

        show_error \
"Required system commands are missing:

${missing}"

        return 1
    fi

    log "System commands verified."

    return 0
}


# ==============================================================================
# RUN COMMAND AS APPLICATION USER
# ==============================================================================

run_as_app_user()
{
    if [ "$(id -u)" -eq 0 ] && [ "${APP_USER}" != "root" ]; then

        runuser -u "${APP_USER}" -- \
            env \
            HOME="${APP_HOME}" \
            USER="${APP_USER}" \
            LOGNAME="${APP_USER}" \
            "$@"

        return $?

    fi

    "$@"

    return $?
}


# ==============================================================================
# PYTHON VIRTUAL ENVIRONMENT
# ==============================================================================

create_venv()
{
    echo
    echo "======================================================================"
    echo "STAGE 1 — PYTHON ENVIRONMENT"
    echo "======================================================================"
    echo
    echo "User:"
    echo "  ${APP_USER}"
    echo
    echo "Virtual environment:"
    echo "  ${VENV_DIR}"
    echo
    echo "No sudo is used."
    echo
    echo "======================================================================"
    echo

    run_as_app_user \
        python3 -m venv "${VENV_DIR}"

    if [ "$?" -ne 0 ]; then

        show_error \
"Python virtual environment creation failed."

        return 1
    fi


    run_as_app_user \
        "${VENV_PYTHON}" -m pip install \
        --upgrade \
        pip \
        setuptools \
        wheel \
        yt-dlp

    if [ "$?" -ne 0 ]; then

        show_error \
"yt-dlp installation failed.

Virtual environment:

${VENV_DIR}"

        return 1
    fi


    if [ ! -x "${VENV_YTDLP}" ]; then

        show_error \
"yt-dlp executable was not created:

${VENV_YTDLP}"

        return 1
    fi


    log "Python environment configured."

    return 0
}


# ==============================================================================
# VERIFY FFMPEG
# ==============================================================================

verify_ffmpeg()
{
    if command -v ffmpeg >/dev/null 2>&1; then

        log "FFmpeg: $(command -v ffmpeg)"

        return 0
    fi


    show_error \
"FFmpeg is unavailable.

FFmpeg is required for MP4 merging."

    return 1
}


# ==============================================================================
# VERIFY YT-DLP
# ==============================================================================

verify_ytdlp()
{
    local version

    version="$(
        "${VENV_YTDLP}" --version 2>&1
    )"

    if [ "$?" -ne 0 ]; then

        show_error \
"yt-dlp failed to execute:

${VENV_YTDLP}"

        return 1
    fi

    log "yt-dlp version: ${version}"

    return 0
}


# ==============================================================================
# WRITE GUI
# ==============================================================================

write_gui()
{
    cat > "${GUI_SCRIPT}" <<'GUI'
#!/usr/bin/env bash

# ==============================================================================
# YOUTUBE PLAYLIST GUI
# ==============================================================================

PROJECT_DIR="${HOME}/Videos/ytgui"

PLAYLIST_FILE="${PROJECT_DIR}/playlists.txt"

DOWNLOAD_ROOT="${PROJECT_DIR}/downloads"

ARCHIVE_ROOT="${PROJECT_DIR}/archive"

LOG_ROOT="${PROJECT_DIR}/logs"

STATUS_ROOT="${PROJECT_DIR}/status"

ARCHIVE_FILE="${ARCHIVE_ROOT}/download-archive.txt"

STATUS_FILE="${STATUS_ROOT}/playlist-status.log"

VENV_DIR="${PROJECT_DIR}/venv"

VENV_YTDLP="${VENV_DIR}/bin/yt-dlp"


# ==============================================================================
# INITIALIZATION
# ==============================================================================

initialize()
{
    mkdir -p \
        "${DOWNLOAD_ROOT}" \
        "${ARCHIVE_ROOT}" \
        "${LOG_ROOT}" \
        "${STATUS_ROOT}"

    touch \
        "${PLAYLIST_FILE}" \
        "${ARCHIVE_FILE}" \
        "${STATUS_FILE}"

    return 0
}


# ==============================================================================
# TERMINAL RESTORATION
# ==============================================================================

restore_terminal()
{
    stty sane 2>/dev/null
    printf '\033[0m'

    return 0
}


# ==============================================================================
# DEPENDENCY CHECK
# ==============================================================================

check_dependencies()
{
    local missing=""

    command -v dialog >/dev/null 2>&1 || missing="${missing}
dialog"

    command -v fzf >/dev/null 2>&1 || missing="${missing}
fzf"

    command -v ffmpeg >/dev/null 2>&1 || missing="${missing}
ffmpeg"

    [ -x "${VENV_YTDLP}" ] || missing="${missing}
yt-dlp"

    if [ -n "${missing}" ]; then

        echo
        echo "======================================================================"
        echo "APPLICATION DEPENDENCY ERROR"
        echo "======================================================================"
        echo
        echo "Missing:"
        echo "${missing}"
        echo
        echo "The GUI remains running."
        echo
        echo "======================================================================"
        echo

        return 1
    fi

    return 0
}


# ==============================================================================
# PLAYLIST COUNT
# ==============================================================================

playlist_count()
{
    awk '
        /^[[:space:]]*https:\/\/(www\.)?youtube\.com\/playlist\?list=/ {
            count++
        }
        END {
            print count + 0
        }
    ' "${PLAYLIST_FILE}" 2>/dev/null

    return 0
}


# ==============================================================================
# ADD PLAYLIST
# ==============================================================================

add_playlist()
{
    local url

    url="$(
        dialog \
            --stdout \
            --title "ADD YOUTUBE PLAYLIST" \
            --inputbox \
            "Paste YouTube playlist URL:" \
            10 90
    )"

    if [ "$?" -ne 0 ]; then
        return 0
    fi

    url="$(printf '%s' "${url}" | tr -d '\r\n')"

    if [ -z "${url}" ]; then
        return 0
    fi

    case "${url}" in

        https://www.youtube.com/playlist\?list=*)
            ;;

        https://youtube.com/playlist\?list=*)
            ;;

        *)
            dialog \
                --title "INVALID URL" \
                --msgbox \
"Invalid YouTube playlist URL.

Required:

https://www.youtube.com/playlist?list=..." \
                12 90

            return 0
            ;;

    esac

    if grep -Fqx "${url}" "${PLAYLIST_FILE}" 2>/dev/null; then

        dialog \
            --title "ALREADY EXISTS" \
            --msgbox \
            "This playlist already exists in playlists.txt." \
            10 80

        return 0
    fi

    printf '%s\n' "${url}" >> "${PLAYLIST_FILE}"

    if [ "$?" -ne 0 ]; then

        dialog \
            --title "WRITE ERROR" \
            --msgbox \
            "Unable to write playlists.txt." \
            10 80

        return 0
    fi

    dialog \
        --title "PLAYLIST ADDED" \
        --msgbox \
"Playlist added successfully.

Database:

${PLAYLIST_FILE}" \
        12 90

    return 0
}


# ==============================================================================
# VIEW PLAYLIST DATABASE
# ==============================================================================

view_playlists()
{
    dialog \
        --title "PLAYLIST DATABASE" \
        --textbox "${PLAYLIST_FILE}" \
        35 120

    return 0
}


# ==============================================================================
# EDIT PLAYLIST DATABASE
# ==============================================================================

edit_playlists()
{
    local editor=""
    local editor_command=""

    if [ -n "${EDITOR}" ]; then

        editor_command="${EDITOR%% *}"

        if command -v "${editor_command}" >/dev/null 2>&1; then
            editor="${EDITOR}"
        fi

    fi


    if [ -z "${editor}" ]; then

        if command -v nano >/dev/null 2>&1; then
            editor="nano"

        elif command -v vim >/dev/null 2>&1; then
            editor="vim"

        elif command -v vi >/dev/null 2>&1; then
            editor="vi"
        fi

    fi


    if [ -z "${editor}" ]; then

        dialog \
            --title "EDITOR UNAVAILABLE" \
            --msgbox \
            "No text editor is installed." \
            10 80

        return 0
    fi


    restore_terminal

    ${editor} "${PLAYLIST_FILE}"

    restore_terminal

    return 0
}


# ==============================================================================
# REMOVE PLAYLIST
# ==============================================================================

remove_playlist()
{
    local selected
    local temporary_file

    selected="$(
        fzf \
            --height=100% \
            --border \
            --multi=0 \
            --prompt="REMOVE > " \
            --header="ENTER = remove | ESC = return" \
            < "${PLAYLIST_FILE}"
    )"

    restore_terminal

    if [ -z "${selected}" ]; then
        return 0
    fi

    temporary_file="${PROJECT_DIR}/.playlists.tmp"

    grep -Fvx "${selected}" "${PLAYLIST_FILE}" \
        > "${temporary_file}"

    if [ "$?" -ne 0 ]; then

        rm -f "${temporary_file}"

        dialog \
            --title "ERROR" \
            --msgbox \
            "Unable to update playlists.txt." \
            10 80

        return 0
    fi

    mv "${temporary_file}" "${PLAYLIST_FILE}"

    if [ "$?" -ne 0 ]; then

        rm -f "${temporary_file}"

        dialog \
            --title "ERROR" \
            --msgbox \
            "Unable to replace playlists.txt." \
            10 80

        return 0
    fi

    dialog \
        --title "PLAYLIST REMOVED" \
        --msgbox \
        "Playlist removed." \
        10 70

    return 0
}


# ==============================================================================
# DOWNLOAD PLAYLIST
# ==============================================================================

download_one()
{
    local url="$1"
    local timestamp
    local log_file
    local result

    timestamp="$(date '+%Y%m%d-%H%M%S-%N')"

    log_file="${LOG_ROOT}/download-${timestamp}.log"

    restore_terminal

    echo
    echo "======================================================================"
    echo "YOUTUBE PLAYLIST DOWNLOAD"
    echo "======================================================================"
    echo
    echo "Playlist:"
    echo "  ${url}"
    echo
    echo "Format:"
    echo "  MP4"
    echo
    echo "Destination:"
    echo "  ${DOWNLOAD_ROOT}"
    echo
    echo "Archive:"
    echo "  ${ARCHIVE_FILE}"
    echo
    echo "Log:"
    echo "  ${log_file}"
    echo
    echo "======================================================================"
    echo

    printf '[%s] START %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" \
        "${url}" >> "${STATUS_FILE}"


    "${VENV_YTDLP}" \
        --ignore-config \
        --format "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]" \
        --merge-output-format mp4 \
        --ffmpeg-location "$(dirname "$(command -v ffmpeg)")" \
        --download-archive "${ARCHIVE_FILE}" \
        --continue \
        --no-overwrites \
        --no-post-overwrites \
        --output "${DOWNLOAD_ROOT}/%(playlist_title)s/%(playlist_index)03d - %(title)s [%(id)s].%(ext)s" \
        --newline \
        "${url}" \
        2>&1 | tee "${log_file}"

    result="${PIPESTATUS[0]}"


    if [ "${result}" -eq 0 ]; then

        printf '[%s] SUCCESS %s\n' \
            "$(date '+%Y-%m-%d %H:%M:%S')" \
            "${url}" >> "${STATUS_FILE}"

    else

        printf '[%s] FAILED result=%s %s\n' \
            "$(date '+%Y-%m-%d %H:%M:%S')" \
            "${result}" \
            "${url}" >> "${STATUS_FILE}"

    fi


    echo
    echo "======================================================================"
    echo "DOWNLOAD RETURNED"
    echo "======================================================================"
    echo
    echo "Result: ${result}"
    echo
    echo "Log:"
    echo "  ${log_file}"
    echo
    echo "The GUI remains available."
    echo
    echo "Press ENTER to return to the GUI."
    echo

    read -r _

    restore_terminal

    return "${result}"
}


# ==============================================================================
# SELECT PLAYLISTS
# ==============================================================================

download_selected()
{
    local selected
    local url
    local success=0
    local failed=0

    if [ "$(playlist_count)" -eq 0 ]; then

        dialog \
            --title "NO PLAYLISTS" \
            --msgbox \
            "playlists.txt contains no playlists." \
            10 80

        return 0
    fi


    selected="$(
        fzf \
            --height=100% \
            --border \
            --multi \
            --prompt="DOWNLOAD > " \
            --header="TAB = select | ENTER = download | ESC = return" \
            < "${PLAYLIST_FILE}"
    )"

    restore_terminal

    if [ -z "${selected}" ]; then
        return 0
    fi


    while IFS= read -r url; do

        if [ -z "${url}" ]; then
            continue
        fi

        case "${url}" in
            \#*)
                continue
                ;;
        esac

        if download_one "${url}"; then
            success=$((success + 1))
        else
            failed=$((failed + 1))
        fi

    done <<< "${selected}"


    dialog \
        --title "DOWNLOAD QUEUE RETURNED" \
        --msgbox \
"Successful:
${success}

Failed:
${failed}

Downloads:
${DOWNLOAD_ROOT}

Logs:
${LOG_ROOT}

The GUI remains running." \
        18 100

    return 0
}


# ==============================================================================
# DOWNLOAD ALL
# ==============================================================================

download_all()
{
    local url
    local success=0
    local failed=0

    dialog \
        --title "DOWNLOAD ALL PLAYLISTS" \
        --yesno \
"Download every playlist in:

${PLAYLIST_FILE}

Format:

MP4" \
        14 90

    if [ "$?" -ne 0 ]; then
        return 0
    fi


    while IFS= read -r url; do

        if [ -z "${url}" ]; then
            continue
        fi

        case "${url}" in
            \#*)
                continue
                ;;
        esac

        if download_one "${url}"; then
            success=$((success + 1))
        else
            failed=$((failed + 1))
        fi

    done < "${PLAYLIST_FILE}"


    dialog \
        --title "DOWNLOAD QUEUE RETURNED" \
        --msgbox \
"Successful:
${success}

Failed:
${failed}

Downloads:
${DOWNLOAD_ROOT}

Status:
${STATUS_FILE}

The GUI remains running." \
        18 100

    return 0
}


# ==============================================================================
# VIEW STATUS
# ==============================================================================

view_status()
{
    if [ ! -s "${STATUS_FILE}" ]; then

        dialog \
            --title "DOWNLOAD STATUS" \
            --msgbox \
            "No download activity has been recorded." \
            10 80

        return 0
    fi


    dialog \
        --title "DOWNLOAD STATUS" \
        --textbox "${STATUS_FILE}" \
        35 140

    return 0
}


# ==============================================================================
# VIEW LOGS
# ==============================================================================

view_logs()
{
    local selected

    selected="$(
        find "${LOG_ROOT}" \
            -type f \
            -name '*.log' \
            -printf '%f\n' 2>/dev/null |
        sort -r |
        fzf \
            --height=100% \
            --border \
            --prompt="LOG > " \
            --header="ENTER = view | ESC = return"
    )"

    restore_terminal

    if [ -z "${selected}" ]; then
        return 0
    fi


    dialog \
        --title "${selected}" \
        --textbox "${LOG_ROOT}/${selected}" \
        40 150

    return 0
}


# ==============================================================================
# MAIN MENU
# ==============================================================================

main_menu()
{
    local choice

    while true; do

        choice="$(
            dialog \
                --stdout \
                --clear \
                --title "YOUTUBE PLAYLIST GUI — MP4" \
                --menu \
"Project:
${PROJECT_DIR}

Playlist database:
${PLAYLIST_FILE}

Playlist count:
$(playlist_count)

Downloads:
${DOWNLOAD_ROOT}

Select operation:" \
                25 110 9 \
                1 "Download Selected Playlist(s) — FZF" \
                2 "Download ALL Playlists" \
                3 "Add Playlist" \
                4 "Remove Playlist" \
                5 "View playlists.txt" \
                6 "Edit playlists.txt" \
                7 "View Download Logs" \
                8 "View Download Status" \
                9 "Return to GUI"
        )"


        case "${choice}" in

            1)
                download_selected
                ;;

            2)
                download_all
                ;;

            3)
                add_playlist
                ;;

            4)
                remove_playlist
                ;;

            5)
                view_playlists
                ;;

            6)
                edit_playlists
                ;;

            7)
                view_logs
                ;;

            8)
                view_status
                ;;

            9|"")
                clear 2>/dev/null
                echo
                echo "======================================================================"
                echo "GUI MENU RETURNED"
                echo "======================================================================"
                echo
                echo "The application remains running."
                echo
                echo "Project:"
                echo "  ${PROJECT_DIR}"
                echo
                echo "======================================================================"
                echo
                ;;

        esac

    done
}


# ==============================================================================
# APPLICATION RUNTIME
# ==============================================================================

clear

echo
echo "======================================================================"
echo "YOUTUBE PLAYLIST GUI"
echo "======================================================================"
echo
echo "Project:"
echo "  ${PROJECT_DIR}"
echo
echo "Playlist database:"
echo "  ${PLAYLIST_FILE}"
echo
echo "Downloads:"
echo "  ${DOWNLOAD_ROOT}"
echo
echo "Output:"
echo "  MP4"
echo
echo "======================================================================"
echo


initialize

if [ "$?" -ne 0 ]; then

    echo
    echo "Initialization failed."
    echo "The process remains running."
    echo

else

    check_dependencies

    if [ "$?" -ne 0 ]; then

        echo
        echo "Dependency check failed."
        echo "The process remains running."
        echo

    else

        main_menu

    fi

fi


# ==============================================================================
# PERSISTENT RUNTIME
# ==============================================================================
#
# There is intentionally no:
#
#     exit
#     quit
#     close
#     stop
#
# There is intentionally no:
#
#     read -r -p "Press ENTER to close..."
#
# The application stays alive.
#
# ==============================================================================

while true; do

    echo
    echo "======================================================================"
    echo "YOUTUBE PLAYLIST GUI IS RUNNING"
    echo "======================================================================"
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "Playlist database:"
    echo "  ${PLAYLIST_FILE}"
    echo
    echo "Downloads:"
    echo "  ${DOWNLOAD_ROOT}"
    echo
    echo "Logs:"
    echo "  ${LOG_ROOT}"
    echo
    echo "Status:"
    echo "  ${STATUS_FILE}"
    echo
    echo "The application remains running."
    echo "======================================================================"
    echo

    sleep 5

done
GUI

    if [ "$?" -ne 0 ]; then

        show_error \
"Unable to write GUI:

${GUI_SCRIPT}"

        return 1
    fi


    chmod 755 "${GUI_SCRIPT}"

    if [ "$?" -ne 0 ]; then

        show_error \
"Unable to make GUI executable:

${GUI_SCRIPT}"

        return 1
    fi


    log "GUI script created."

    return 0
}


# ==============================================================================
# VERIFY PROJECT OWNERSHIP
# ==============================================================================

verify_project_owner()
{
    local owner

    owner="$(stat -c '%U' "${PROJECT_DIR}" 2>/dev/null)"

    if [ -z "${owner}" ]; then

        show_error \
"Unable to determine project ownership:

${PROJECT_DIR}"

        return 1
    fi


    if [ "${owner}" != "${APP_USER}" ]; then

        show_error \
"Incorrect project ownership.

Expected:
${APP_USER}

Actual:
${owner}

Project:
${PROJECT_DIR}"

        return 1
    fi


    log "Project ownership verified."

    return 0
}


# ==============================================================================
# LAUNCH GUI
# ==============================================================================
#
# Stage 2 is explicitly returned to the normal user if the bootstrap was
# launched through sudo.
#
# ==============================================================================

launch_gui()
{
    echo
    echo "======================================================================"
    echo "STAGE 2 — GUI APPLICATION"
    echo "======================================================================"
    echo
    echo "User:"
    echo "  ${APP_USER}"
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "sudo is no longer used."
    echo
    echo "======================================================================"
    echo


    if [ "$(id -u)" -eq 0 ] && [ "${APP_USER}" != "root" ]; then

        runuser -u "${APP_USER}" -- \
            env \
            HOME="${APP_HOME}" \
            USER="${APP_USER}" \
            LOGNAME="${APP_USER}" \
            bash "${GUI_SCRIPT}"

        GUI_RESULT="$?"

    else

        bash "${GUI_SCRIPT}"

        GUI_RESULT="$?"

    fi


    return "${GUI_RESULT}"
}


# ==============================================================================
# BOOTSTRAP
# ==============================================================================

bootstrap()
{
    validate_application_user

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    create_project

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    create_playlist_file

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    detect_os

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    stage0_sudo

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    install_system_packages

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    verify_system_commands

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    create_venv

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    verify_ffmpeg

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    verify_ytdlp

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    write_gui

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    verify_project_owner

    if [ "$?" -ne 0 ]; then
        return 1
    fi


    log "Bootstrap completed."

    return 0
}


# ==============================================================================
# START
# ==============================================================================

bootstrap

BOOTSTRAP_RESULT="$?"


if [ "${BOOTSTRAP_RESULT}" -eq 0 ]; then

    launch_gui

    GUI_RESULT="$?"

else

    GUI_RESULT="${BOOTSTRAP_RESULT}"

    echo
    echo "======================================================================"
    echo "BOOTSTRAP ERROR"
    echo "======================================================================"
    echo
    echo "Result:"
    echo "  ${BOOTSTRAP_RESULT}"
    echo
    echo "GUI was not started because bootstrap validation failed."
    echo
    echo "The bootstrap process remains running."
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "Log:"
    echo "  ${BOOTSTRAP_LOG}"
    echo
    echo "======================================================================"
    echo

fi


# ==============================================================================
# PERSISTENT BOOTSTRAP RUNTIME
# ==============================================================================
#
# The bootstrap process itself never terminates.
#
# No exit.
# No quit.
# No close.
# No stop.
#
# ==============================================================================

while true; do

    echo
    echo "======================================================================"
    echo "YOUTUBE PLAYLIST GUI BOOTSTRAP PROCESS IS RUNNING"
    echo "======================================================================"
    echo
    echo "Bootstrap result:"
    echo "  ${BOOTSTRAP_RESULT}"
    echo
    echo "GUI result:"
    echo "  ${GUI_RESULT}"
    echo
    echo "Project:"
    echo "  ${PROJECT_DIR}"
    echo
    echo "Playlist database:"
    echo "  ${PLAYLIST_FILE}"
    echo
    echo "Downloads:"
    echo "  ${DOWNLOAD_ROOT}"
    echo
    echo "Archive:"
    echo "  ${ARCHIVE_FILE}"
    echo
    echo "Logs:"
    echo "  ${LOG_ROOT}"
    echo
    echo "Status:"
    echo "  ${STATUS_FILE}"
    echo
    echo "Bootstrap log:"
    echo "  ${BOOTSTRAP_LOG}"
    echo
    echo "The process remains alive."
    echo "======================================================================"
    echo

    sleep 5

done
