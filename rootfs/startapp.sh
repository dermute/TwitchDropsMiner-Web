#!/bin/sh
#
# Start Twitch Drops Miner.
#

set -u

DATA_DIR="${TDM_DATA_DIR:-/config/app}"
RUN_DIR=/var/run/tdm
PID_FILE="${RUN_DIR}/app.pid"
RESTART_DELAY="${TDM_RESTART_DELAY:-300}"
CPU_WATCHDOG="${TDM_CPU_WATCHDOG:-1}"

# Read live members of the miner's isolated group. The PyInstaller launcher
# can sit idle while its child uses a full core.
miner_group() {
    LC_ALL=C awk -v group="${APP_PID}" -v parent="$$" -v mode="$1" '
        BEGIN {
            if (mode == "sample") {
                if ((getline uptime < "/proc/uptime") != 1)
                    exit 1
                split(uptime, clock, " ")
                print clock[1]
            }

            for (i = 1; i < ARGC; i++) {
                if ((getline stat < ARGV[i]) != 1) {
                    close(ARGV[i])
                    continue
                }
                close(ARGV[i])
                pid = stat + 0
                # The command name in parentheses can contain spaces and ")".
                sub(/^.*\) /, "", stat)
                if (split(stat, field, " ") < 20 || field[1] == "Z" ||
                    field[3] != group || field[4] != group)
                    continue
                if (pid == group) {
                    if (field[2] != parent)
                        exit 1
                    found_leader = 1
                }
                found_member = 1
                if (mode == "sample")
                    printf "%d %s %.0f\n", pid, field[20], field[12] + field[13]
            }
            exit !(mode == "sample" ? found_leader : found_member)
        }
    ' /proc/[0-9]*/stat
}

cpu_usage() {
    LC_ALL=C awk -v previous="$1" -v current="$2" -v duration="$3" -v hz="${CPU_HZ}" '
        BEGIN {
            split(previous, old, "\n")
            count = split(current, new, "\n")
            elapsed = new[1] - old[1]
            if (old[1] == "" || elapsed <= 0 || elapsed > 10) {
                print "0 0"
                exit
            }
            for (i = 2; i in old; i++) {
                split(old[i], field, " ")
                ticks[field[1], field[2]] = field[3]
            }
            for (i = 2; i <= count; i++) {
                split(new[i], field, " ")
                if ((field[1], field[2]) in ticks)
                    delta += field[3] - ticks[field[1], field[2]]
            }
            usage = 100 * delta / (elapsed * hz)
            duration = usage >= 90 ? duration + elapsed : 0
            printf "%.2f %.0f\n", duration, usage
        }
    '
}

watch_miner_cpu() {
    watchdog_sleep=
    trap '
        if [ -n "${watchdog_sleep}" ]; then
            kill "${watchdog_sleep}" 2> /dev/null
            wait "${watchdog_sleep}" 2> /dev/null
        fi
        exit 0
    ' TERM INT

    previous=
    duration=0
    while kill -0 "$$" 2> /dev/null && kill -0 "${APP_PID}" 2> /dev/null; do
        if sample="$(miner_group sample)"; then
            measurement="$(cpu_usage "${previous}" "${sample}" "${duration}")"
            duration="${measurement%% *}"
            if [ "${duration%.*}" -ge 300 ]; then
                echo "CPU watchdog: miner used at least 90% of one core for ${duration} seconds (latest sample: ${measurement#* }%)."
                kill -USR1 "$$" 2> /dev/null
                return
            fi
            previous="${sample}"
        else
            previous=
            duration=0
        fi
        sleep 5 &
        watchdog_sleep="$!"
        wait "${watchdog_sleep}"
        watchdog_sleep=
    done
}

# shellcheck disable=SC2329 # Invoked by the USR1 trap.
recover_miner() {
    # Keep recovery in the launcher so the watchdog cannot signal a stale
    # miner after the launcher has exited or started shutting down.
    [ "${stopping}" -eq 0 ] && miner_group sample > /dev/null || return 0
    kill -TERM "-${APP_PID}" 2> /dev/null || return 0
    recovered=1
    echo "CPU watchdog: sent SIGTERM to the miner. Waiting up to 30 seconds."

    remaining=30
    while miner_group alive; do
        if [ "${remaining}" -eq 0 ]; then
            echo "CPU watchdog: miner is still running. Sending SIGKILL."
            kill -KILL "-${APP_PID}" 2> /dev/null
            return
        fi
        sleep 1
        remaining=$((remaining - 1))
    done
}

if [ ! -f "${DATA_DIR}/.tdm-exec" ]; then
    echo "No Twitch Drops Miner build is installed in ${DATA_DIR}."
    echo "Check the container log for errors reported during initialization."
    exit 1
fi

EXEC_NAME="$(cat "${DATA_DIR}/.tdm-exec")"

if [ ! -f "${DATA_DIR}/${EXEC_NAME}" ]; then
    echo "The miner executable '${EXEC_NAME}' is missing from ${DATA_DIR}."
    exit 1
fi

cd "${DATA_DIR}" || exit 1
[ -x "./${EXEC_NAME}" ] || chmod +x "./${EXEC_NAME}"

# The miner keeps all its persistent files (settings.json, cookies.jar, cache/,
# log.txt) next to its own executable, which is why it is installed under
# /config rather than somewhere in the image.
echo "Starting '${EXEC_NAME}' from ${DATA_DIR}..."

if [ "${CPU_WATCHDOG}" = 1 ] && [ "${KEEP_APP_RUNNING:-1}" = 1 ]; then
    CPU_HZ="$(getconf CLK_TCK 2> /dev/null)" || CPU_HZ=0
    if [ "${CPU_HZ}" -le 0 ] || ! command -v setsid > /dev/null || ! command -v awk > /dev/null; then
        echo "CPU watchdog: required tools unavailable. Starting without CPU monitoring."
        CPU_WATCHDOG=0
    fi
else
    CPU_WATCHDOG=0
fi

APP_PID=
stopping=0
recovered=0
wait_interrupted=0
trap '
    stopping=1
    wait_interrupted=1
    if [ -n "${APP_PID}" ]; then
        kill -TERM "${APP_PID}" 2> /dev/null
    fi
' TERM INT

if [ "${CPU_WATCHDOG}" = 1 ]; then
    # shellcheck disable=SC2086 # TDM_ARGS holds several arguments.
    setsid "./${EXEC_NAME}" ${TDM_ARGS:-} &
else
    # shellcheck disable=SC2086 # TDM_ARGS holds several arguments.
    "./${EXEC_NAME}" ${TDM_ARGS:-} &
fi
APP_PID="$!"
if [ "${stopping}" -eq 1 ]; then
    kill -TERM "${APP_PID}" 2> /dev/null
fi

mkdir -p "${RUN_DIR}" 2> /dev/null
echo "${APP_PID}" > "${PID_FILE}" 2> /dev/null

if [ "${CPU_WATCHDOG}" = 1 ] && [ "${stopping}" -eq 0 ]; then
    trap 'wait_interrupted=1; recover_miner' USR1
    watch_miner_cpu &
    WATCHDOG_PID="$!"
else
    WATCHDOG_PID=
fi

# `wait` returns as soon as a signal is caught, which is not necessarily the
# moment the miner terminates.
while :; do
    wait_interrupted=0
    wait "${APP_PID}"
    rc="$?"
    [ "${wait_interrupted}" -eq 1 ] || break
done
if [ -n "${WATCHDOG_PID}" ]; then
    kill -TERM "${WATCHDOG_PID}" 2> /dev/null
    wait "${WATCHDOG_PID}" 2> /dev/null
fi
if [ "${recovered}" -eq 1 ] || [ "${stopping}" -eq 1 ]; then
    rc=143
fi

rm -f "${PID_FILE}" 2> /dev/null

# Exit codes are documented in the manual.txt shipped with the miner.
case "${rc}" in
    0)
        echo "Twitch Drops Miner exited normally."
        ;;
    1)
        echo "Twitch Drops Miner exited because of a CAPTCHA request or a fatal"
        echo "exception.  Open the web interface and complete the login, or check"
        echo "${DATA_DIR}/log.txt for details."
        ;;
    2)
        echo "Twitch Drops Miner rejected its command line arguments."
        echo "Check the value of TDM_ARGS: '${TDM_ARGS:-}'."
        ;;
    3)
        echo "Another instance of Twitch Drops Miner is already running and holds"
        echo "the lock on ${DATA_DIR}.  Make sure only one container uses this"
        echo "configuration directory."
        ;;
    4)
        echo "Twitch Drops Miner could not load ${DATA_DIR}/settings.json."
        echo "Fix or remove the file to continue."
        ;;
    130|143)
        # Terminated on purpose, including watchdog recovery and shutdown.
        echo "Twitch Drops Miner was terminated."
        ;;
    *)
        echo "Twitch Drops Miner exited with code ${rc}."
        ;;
esac

# With KEEP_APP_RUNNING enabled the supervisor restarts this script as soon as it
# exits.  Pace the restarts so that a permanent failure does not turn into a busy
# loop hammering Twitch.  A termination that was asked for is restarted right
# away.
if [ "${rc}" -ne 0 ] \
    && [ "${rc}" -ne 130 ] && [ "${rc}" -ne 143 ] \
    && [ "${RESTART_DELAY}" -gt 0 ]; then
    echo "Waiting ${RESTART_DELAY} seconds before exiting, to slow down restarts."
    trap 'kill "${SLEEP_PID}" 2> /dev/null; exit "${rc}"' TERM INT
    sleep "${RESTART_DELAY}" &
    SLEEP_PID="$!"
    wait "${SLEEP_PID}"
fi

exit "${rc}"

# vim:ft=sh:ts=4:sw=4:et:sts=4
