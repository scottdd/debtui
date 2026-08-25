// This is free and unencumbered software released into the public domain.
// See the UNLICENSE file or https://unlicense.org/ for details.

package main

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:encoding/json"
import "core:time"
import "core:path/filepath"
import "core:sys/posix"

// Background details refresh: a short-lived `debtui --refresh-cache` helper
// writes ~/.cache/debtui/<pkg>.json and refresh-state.json. The TUI never
// blocks on catalog/installed show; it rehydrates when generation advances.
//
// Queue: installed (24h) first, then everyone else (7d). GitHub-ish shows
// are capped per rolling hour; the TUI respawns when next_eligible allows.

REFRESH_STATE_NAME :: "refresh-state.json"
REFRESH_LOCK_NAME  :: "refresh-state.lock"

GITHUB_SHOWS_PER_HOUR  :: 45
REFRESH_MIN_GAP_SECONDS :: 2
REFRESH_FAIL_BACKOFF_SECONDS :: 60

Refresh_State :: struct {
    pid:                    i64    `json:"pid"`,
    next_eligible_unix:     i64    `json:"next_eligible_unix"`,
    last_finish_unix:       i64    `json:"last_finish_unix"`,
    phase:                  string `json:"phase"`,
    generation:             i64    `json:"generation"`,
    last_error:             string `json:"last_error"`,
    github_window_start:    i64    `json:"github_window_start"`,
    github_shows_in_window: i64    `json:"github_shows_in_window"`,
}

get_refresh_state_path :: proc() -> string {
    dir := get_cache_dir()
    joined, _ := filepath.join({dir, REFRESH_STATE_NAME})
    return joined
}

get_refresh_lock_path :: proc() -> string {
    dir := get_cache_dir()
    joined, _ := filepath.join({dir, REFRESH_LOCK_NAME})
    return joined
}

free_refresh_state :: proc(s: ^Refresh_State) {
    if s.phase != "" {
        delete(s.phase)
        s.phase = ""
    }
    if s.last_error != "" {
        delete(s.last_error)
        s.last_error = ""
    }
}

refresh_pid_live :: proc(pid: i64) -> bool {
    if pid <= 0 {
        return false
    }
    r := posix.kill(posix.pid_t(pid), .NONE)
    if r == .OK {
        return true
    }
    // EPERM: process exists but we cannot signal it.
    return posix.get_errno() == .EPERM
}

// Exclusive lock on refresh-state.lock. nonblock: fail immediately if busy.
refresh_lock :: proc(nonblock: bool) -> (posix.FD, bool) {
    if !ensure_cache_dir() {
        return -1, false
    }
    path := get_refresh_lock_path()
    defer delete(path)
    path_c := strings.clone_to_cstring(path, context.temp_allocator)
    fd := posix.open(path_c, {.RDWR, .CREAT}, {.IRUSR, .IWUSR})
    if fd < 0 {
        return -1, false
    }
    op := i32(LOCK_EX)
    if nonblock {
        op |= LOCK_NB
    }
    if flock(c.int(fd), op) != 0 {
        posix.close(fd)
        return -1, false
    }
    return fd, true
}

refresh_unlock :: proc(fd: posix.FD) {
    if fd < 0 {
        return
    }
    _ = flock(c.int(fd), LOCK_UN)
    posix.close(fd)
}

load_refresh_state :: proc() -> (Refresh_State, bool) {
    path := get_refresh_state_path()
    defer delete(path)
    if !os.exists(path) {
        return {}, false
    }
    data, read_err := os.read_entire_file_from_path(path, context.allocator)
    if read_err != nil {
        return {}, false
    }
    defer delete(data, context.allocator)
    st: Refresh_State
    if json.unmarshal(data, &st) != nil {
        return {}, false
    }
    return st, true
}

save_refresh_state :: proc(st: Refresh_State) -> bool {
    if !ensure_cache_dir() {
        return false
    }
    data, err := json.marshal(st)
    if err != nil {
        return false
    }
    defer delete(data, context.allocator)

    path := get_refresh_state_path()
    defer delete(path)
    tmp := strings.concatenate({path, ".tmp"})
    defer delete(tmp)
    if os.write_entire_file(tmp, data) != nil {
        os.remove(tmp)
        return false
    }
    if os.rename(tmp, path) != nil {
        os.remove(tmp)
        return false
    }
    return true
}

// True if this updater's `deb-get show` typically hits GitHub/GitLab/web.
githubish_updater :: proc(updater: string) -> bool {
    u := strings.trim_space(updater)
    if u == "apt" || u == "ppa" {
        return false
    }
    return true
}

reset_github_window_if_needed :: proc(st: ^Refresh_State, now: i64) {
    if st.github_window_start <= 0 || now - st.github_window_start >= 3600 {
        st.github_window_start = now
        st.github_shows_in_window = 0
    }
}

// After a chunk: next-eligible time from GitHub budget, or `idle_next` if done.
refresh_schedule_after_chunk :: proc(st: ^Refresh_State, github_in_chunk: i64, wrote: int, more_work: bool, rate_limited: bool, now: i64, idle_next: i64) {
    st.last_finish_unix = now
    reset_github_window_if_needed(st, now)
    if github_in_chunk > 0 {
        st.github_shows_in_window += github_in_chunk
    }

    if rate_limited {
        st.next_eligible_unix = now + 3600
        st.last_error = "GitHub API rate limit exceeded"
        return
    }

    if wrote == 0 && more_work {
        st.next_eligible_unix = now + REFRESH_FAIL_BACKOFF_SECONDS
        return
    }

    if !more_work {
        st.phase = "idle"
        st.next_eligible_unix = idle_next
        if st.next_eligible_unix < now + REFRESH_MIN_GAP_SECONDS {
            st.next_eligible_unix = now + REFRESH_MIN_GAP_SECONDS
        }
        return
    }

    if st.github_shows_in_window >= GITHUB_SHOWS_PER_HOUR {
        st.next_eligible_unix = st.github_window_start + 3600
    } else {
        st.next_eligible_unix = now + REFRESH_MIN_GAP_SECONDS
    }
}

// Earliest time any cached details become stale (installed 24h, others 7d).
soonest_refresh_due :: proc(installed, available: []string, now: i64) -> i64 {
    soonest: i64 = 0
    consider :: proc(due: i64, soonest: ^i64) {
        if soonest^ == 0 || due < soonest^ {
            soonest^ = due
        }
    }

    inst_set := make(map[string]bool)
    defer delete(inst_set)
    for pkg in installed {
        inst_set[pkg] = true
        _, at, ok := load_cached_details_meta(pkg)
        if !ok {
            consider(now, &soonest)
        } else {
            consider(at + UPDATE_SCAN_MAX_AGE_SECONDS, &soonest)
        }
    }
    for pkg in available {
        if inst_set[pkg] do continue
        _, at, ok := load_cached_details_meta(pkg)
        if !ok {
            consider(now, &soonest)
        } else {
            consider(at + CACHE_TTL_SECONDS, &soonest)
        }
    }
    if soonest == 0 {
        return now + UPDATE_SCAN_MAX_AGE_SECONDS
    }
    return soonest
}

cache_stale_for_catalog :: proc(pkg: string) -> bool {
    _, _, ok := load_cached_details_meta(pkg)
    return !ok
}

// Fill `need` with up to `limit` stale names: installed (24h) first, then others (7d).
collect_refresh_chunk :: proc(installed, available: []string, limit: int) -> [dynamic]string {
    need := make([dynamic]string, 0, limit)
    if limit <= 0 {
        return need
    }
    seen := make(map[string]bool)
    defer delete(seen)

    for pkg in installed {
        if len(need) >= limit do break
        if cache_stale_for_update_scan(pkg) {
            append(&need, pkg)
            seen[pkg] = true
        }
    }
    for pkg in available {
        if len(need) >= limit do break
        if seen[pkg] do continue
        if cache_stale_for_catalog(pkg) {
            append(&need, pkg)
            seen[pkg] = true
        }
    }
    return need
}

count_stale_refresh :: proc(installed, available: []string) -> (installed_n: int, catalog_n: int) {
    inst_set := make(map[string]bool)
    defer delete(inst_set)
    for pkg in installed {
        inst_set[pkg] = true
        if cache_stale_for_update_scan(pkg) {
            installed_n += 1
        }
    }
    for pkg in available {
        if inst_set[pkg] do continue
        if cache_stale_for_catalog(pkg) {
            catalog_n += 1
        }
    }
    return
}

refresh_should_spawn :: proc(st: Refresh_State, now: i64) -> bool {
    if refresh_pid_live(st.pid) {
        return false
    }
    if st.last_finish_unix > 0 && now - st.last_finish_unix < REFRESH_MIN_GAP_SECONDS {
        return false
    }
    return now >= st.next_eligible_unix
}

reap_refresh_children :: proc() {
    status: c.int
    for {
        w := posix.waitpid(-1, &status, {.NOHANG})
        if w <= 0 {
            break
        }
    }
}

spawn_refresh_helper :: proc() -> (posix.pid_t, bool) {
    exe := os.args[0]
    if exe == "" {
        return 0, false
    }

    exe_c := strings.clone_to_cstring(exe, context.temp_allocator)
    flag_c := strings.clone_to_cstring("--refresh-cache", context.temp_allocator)

    argv: [4]cstring
    n := 0
    argv[n] = exe_c; n += 1
    argv[n] = flag_c; n += 1
    if verbose {
        argv[n] = strings.clone_to_cstring("--verbose", context.temp_allocator)
        n += 1
    }
    argv[n] = nil

    pid: posix.pid_t
    err: posix.Errno
    if strings.contains_rune(exe, '/') {
        err = posix.posix_spawn(&pid, exe_c, nil, nil, raw_data(argv[:]), posix.environ)
    } else {
        err = posix.posix_spawnp(&pid, exe_c, nil, nil, raw_data(argv[:]), posix.environ)
    }
    if err != .NONE || pid <= 0 {
        return 0, false
    }
    return pid, true
}

copy_refresh_budget :: proc(dst: ^Refresh_State, src: Refresh_State) {
    dst.generation = src.generation
    dst.next_eligible_unix = src.next_eligible_unix
    dst.last_finish_unix = src.last_finish_unix
    dst.github_window_start = src.github_window_start
    dst.github_shows_in_window = src.github_shows_in_window
}

// TUI: flock + spawn if work remains. Writes child pid into state while locked.
maybe_spawn_refresh_helper :: proc() -> bool {
    lk, ok := refresh_lock(true)
    if !ok {
        return false
    }
    defer refresh_unlock(lk)

    st, loaded := load_refresh_state()
    defer if loaded do free_refresh_state(&st)
    now := time.to_unix_seconds(time.now())
    if !refresh_should_spawn(st, now) {
        return false
    }

    child, spawned := spawn_refresh_helper()
    if !spawned {
        return false
    }

    out: Refresh_State
    copy_refresh_budget(&out, st)
    out.pid = i64(child)
    out.phase = "catalog"
    _ = save_refresh_state(out)
    return true
}

run_refresh_helper :: proc() -> int {
    if !ensure_cache_dir() {
        fmt.eprintln("debtui --refresh-cache: cannot create cache dir")
        return 1
    }

    avail, ok1 := get_available_packages()
    inst, ok2 := get_installed_packages()
    if !ok1 || !ok2 {
        if len(avail) > 0 do free_string_list(avail)
        if len(inst) > 0 do free_string_list(inst)
        fmt.eprintln("debtui --refresh-cache: failed to query deb-get")
        return 1
    }
    defer {
        free_string_list(avail)
        free_string_list(inst)
    }

    self := i64(posix.getpid())
    st: Refresh_State

    {
        lk, locked := refresh_lock(false)
        if !locked {
            return 0
        }
        defer refresh_unlock(lk)

        disk, loaded := load_refresh_state()
        if loaded {
            if disk.pid != 0 && disk.pid != self && refresh_pid_live(disk.pid) {
                free_refresh_state(&disk)
                return 0
            }
            copy_refresh_budget(&st, disk)
            free_refresh_state(&disk)
        }
        st.pid = self
        inst_n, _ := count_stale_refresh(inst, avail)
        if inst_n > 0 {
            st.phase = "installed"
        } else {
            st.phase = "catalog"
        }
        st.last_error = ""
        _ = save_refresh_state(st)
    }

    need := collect_refresh_chunk(inst, avail, DETAILS_FETCH_CHUNK)
    defer delete(need)

    wrote := 0
    github_n: i64 = 0
    rate_limited := false

    if len(need) > 0 {
        fetched := fetch_package_details_batch(need[:])
        rate_limited = debget_saw_rate_limit
        for d in fetched {
            if githubish_updater(d.updater) {
                github_n += 1
            }
            wrote += 1
            free_details(d)
        }
        delete(fetched)
        if wrote < len(need) {
            github_n += i64(len(need) - wrote)
        }
    }

    {
        lk, locked := refresh_lock(false)
        if !locked {
            return 0
        }
        defer refresh_unlock(lk)

        disk, dok := load_refresh_state()
        if dok {
            copy_refresh_budget(&st, disk)
            free_refresh_state(&disk)
        }
        now := time.to_unix_seconds(time.now())
        if wrote > 0 {
            st.generation += 1
        }
        more_inst, more_cat := count_stale_refresh(inst, avail)
        more := more_inst + more_cat > 0
        if more_inst > 0 {
            st.phase = "installed"
        } else if more_cat > 0 {
            st.phase = "catalog"
        } else {
            st.phase = "idle"
        }
        idle_next := now + UPDATE_SCAN_MAX_AGE_SECONDS
        if !more {
            idle_next = soonest_refresh_due(inst, avail, now)
        }
        refresh_schedule_after_chunk(&st, github_n, wrote, more, rate_limited, now, idle_next)
        st.pid = 0
        _ = save_refresh_state(st)
    }

    return 0
}
