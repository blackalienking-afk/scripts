#!/bin/bash

# Define the execution engine
run_advanced_backup() {
    local src="$1"
    local dest="$2"
    local cb_links="$3"     # --safe-links
    local cb_perms="$4"     # -p (implied by -a, explicitly dropped if false)
    local cb_times="$5"     # -t (implied by -a, explicitly dropped if false)
    local cb_checksum="$6"  # -c / --checksum
    local cb_dryrun="$7"    # -n / --dry-run
    local rb_syncmode="$8"  # "Standard Sync" OR "Mirror Copy" OR "Move (Delete Source)"

    # 1. Enforce Selection Validation
    if [ -z "$src" ] || [ -z "$dest" ]; then
        yad --error --title="Error" --text="<b>Action Blocked:</b>\nYou must select both a Source and a Destination folder first." --width=450 --button="OK:0"
        return 1
    fi
    if [ ! -d "$src" ]; then
        yad --error --title="Error" --text="The selected Source folder does not exist." --width=450 --button="OK:0"
        return 1
    fi
    if [ "$src" == "$dest" ]; then
        yad --error --title="Error" --text="Source and Destination folders cannot be identical." --width=450 --button="OK:0"
        return 1
    fi

    # 2. Dynamically Assemble the Engine Flag Array
    # Base Max-Speed Parameters (-a=archive, -H=hardlinks, -A=acls, -W=whole-file)
    # We unroll '-a' to granularly honor user checkbox preferences if unselected
    local flags=("-HAW" "--no-compress" "--info=progress2" "-r")

    # [Option 1 & 2] Symlinks & Hardlinks Handling
    if [ "$cb_links" == "TRUE" ]; then
        flags+=("--safe-links")
    else
        flags+=("-l") # Standard symlink copy
    fi

    # [Option 3] File Permissions
    if [ "$cb_perms" == "TRUE" ]; then flags+=("-p"); fi

    # [Option 4] Modification Timestamps
    if [ "$cb_times" == "TRUE" ]; then flags+=("-t"); fi

    # [Option 5] Heavy Checksum Verification (Overrides fast-timestamp checking)
    if [ "$cb_checksum" == "TRUE" ]; then flags+=("-c"); fi

    # [Option 6, 7 & 8] Flow Modes (Exclusive Radio Actions)
    if [ "$rb_syncmode" == "Mirror Copy" ]; then
        flags+=("--delete") # Wipe files from target if missing from source
    elif [ "$rb_syncmode" == "Move (Delete Source)" ]; then
        flags+=("--remove-source-files") # True Cut -> Paste behavior
    fi

    # [Option 9] Dry-Run Simulation Mode
    if [ "$cb_dryrun" == "TRUE" ]; then flags+=("-n"); fi

    # Create destination subdirectory path safely
    if [ "$cb_dryrun" != "TRUE" ]; then mkdir -p "$dest"; fi

    # 3. Stream Engine Pipeline
    (
    rsync "${flags[@]}" "$src/" "$dest/" | \
    awk -v RS='\r' '/%/ {
        match($0, /[0-9]+%/); 
        pct=substr($0, RSTART, RLENGTH-1); 
        if(pct!="") { print pct; print "# Syncing Data Flow: " pct "%"; fflush(); }
    }'
    ) | yad --progress --title="Data Pipeline" --text="Initializing hardware sync..." --percentage=0 --auto-close --width=400 --fixed

    # 4. Success Evaluation & Sync Actions
    local status=${PIPESTATUS[0]}
    
    if [ $status -eq 0 ]; then
        if [ "$cb_dryrun" == "TRUE" ]; then
            yad --info --title="Simulation Complete" --text="Dry Run finished successfully!\nNo changes were physically made to disk." --width=400 --button="OK:0"
        else
            # [Option 10] Physical Buffer Flushing Verification Step
            (sync) | yad --progress --pulsate --title="Finishing" --text="Finalizing data sync to hardware sectors..." --auto-close --width=400 --fixed
            yad --info --title="Done" --text="Operation completed successfully!" --width=350 --button="OK:0"
        fi
    else
        yad --error --title="Failed" --text="Transfer engine error code: $status\nCheck storage capacity or permissions." --width=400 --button="OK:0"
    fi
}
export -f run_advanced_backup

# Generate Complex Graphical UI Interface
yad --form --title="Advanced Backup Engine Control" --width=520 --fixed \
    --text="<b>Select Directories and Engine Behavior:</b>" \
    --field="Source Folder:DIR" "" \
    --field="Destination Folder:DIR" "" \
    --field="Ignore Unsafe Symlinks Outside Source:CB" "FALSE" \
    --field="Preserve Exact Permissions & Ownership:CB" "TRUE" \
    --field="Preserve Modification Timestamps:CB" "TRUE" \
    --field="Verify Integrity via Checksum (Slower):CB" "FALSE" \
    --field="Dry Run Simulation Only (No Writing):CB" "FALSE" \
    --field="Execution Sync Mode:CB" "Standard Sync!Mirror Copy!Move (Delete Source)" \
    --button="Run Backup:bash -c 'run_advanced_backup \"%1\" \"%2\" \"%3\" \"%4\" \"%5\" \"%6\" \"%7\" \"%8\"'" \
    --button="Exit:1"
