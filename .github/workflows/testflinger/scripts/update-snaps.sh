#!/usr/bin/env bash
set -e

# Trigger a refresh of all the snaps. This will likely cause the system to restart a few times.
echo "Force refresh all snaps"
# shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "sudo snap refresh --no-wait" || true

# interval kept short so a settle that finishes mid-wait is picked up quickly;
# max_iterations scaled to preserve the ~30min (1800s) overall ceiling.
max_iterations=90
interval=20 # seconds
iteration=0
max_refresh_retries=3
refresh_retries=0
while true; do
  # Check if server is online and there are no snapd changes in progress
  # shellcheck disable=SC2086,SC2029  # $SSH_OPTS is an intentional multi-arg split; the script is expanded client-side by design
  if ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "$(<$SCRIPTS/check-snap-changes.sh)"; then
    echo "Checking snapd version"
    # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
    ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "sudo snap list snapd" || true

    echo "Checking snapd support for components"
    # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
    if ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "snap components"; then
      echo "Snapd has component support"

      # A refresh that failed and rolled back still settles, so ask the store
      # whether anything is left. Give up after a few tries and let setup
      # report what is missing.
      # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
      pending=$(ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "snap refresh --list 2>/dev/null") || pending="(cannot list refreshes)"
      if [ -z "$pending" ]; then
        echo "All snaps up to date"
        break
      fi
      echo "Snaps still have updates"
      echo "$pending"
      refresh_retries=$((refresh_retries + 1))
      if ((refresh_retries > max_refresh_retries)); then
        echo "Giving up on refreshing after $max_refresh_retries retries"
        break
      fi
      echo "Trying to refresh snaps again"
      # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
      ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "sudo snap refresh --no-wait" || true
    else
      echo "Snapd does not support components"

      # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
      if ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "[ -f /run/snapd/reboot-required ]"; then
        echo "A restart is pending"
        # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
        ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "(sleep 3 && sudo reboot) &"
      else
        echo "Trying to refresh snaps again"
        # shellcheck disable=SC2086  # $SSH_OPTS is an intentional multi-arg split
        ssh $SSH_OPTS $DEVICE_USER@$DEVICE_IP "sudo snap refresh --no-wait" || true
      fi
    fi
  fi

  # Timeout and fail if it takes too long
  iteration=$((iteration + 1))
  if ((iteration >= max_iterations)); then
    echo "Timeout waiting for snaps to update"
    exit 1
  fi

  # Server is either offline, or there are still snapd changes in progress, wait before checking again
  sleep $interval
done
