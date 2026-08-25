// This is free and unencumbered software released into the public domain.
// See the UNLICENSE file or https://unlicense.org/ for details.

package main

import "core:strings"
import "core:testing"

@(test)
test_is_package_name :: proc(t: ^testing.T) {
    testing.expect(t, is_package_name("1password"))
    testing.expect(t, is_package_name("alsa-scarlett-gui"))
    testing.expect(t, is_package_name("azure-cli"))
    testing.expect(t, !is_package_name(""))
    testing.expect(t, !is_package_name("WARNING! Cached file /var/cache/deb-get/foo.json_extract is empty or missing."))
    testing.expect(t, !is_package_name("/var/cache/deb-get/foo.json_extract"))
    testing.expect(t, !is_package_name("[*] WARNING! Cached file"))
}

@(test)
test_parse_package_list_skips_warnings :: proc(t: ^testing.T) {
    raw := strings.clone(
        "1password\n" +
        "  [\x1b[33m*\x1b[0m] WARNING! Cached file /var/cache/deb-get/activitywatch.json_extract is empty or missing.\n" +
        "activitywatch\n" +
        "\n" +
        "  [+] Updating something\n" +
        "agena\n",
    )
    pkgs := parse_package_list_output(raw)
    defer {
        for p in pkgs {
            delete(p)
        }
        delete(pkgs)
    }
    testing.expect_value(t, len(pkgs), 3)
    if len(pkgs) == 3 {
        testing.expect_value(t, pkgs[0], "1password")
        testing.expect_value(t, pkgs[1], "activitywatch")
        testing.expect_value(t, pkgs[2], "agena")
    }
}

@(test)
test_githubish_updater :: proc(t: ^testing.T) {
    testing.expect(t, githubish_updater("deb-get"))
    testing.expect(t, githubish_updater(""))
    testing.expect(t, !githubish_updater("apt"))
    testing.expect(t, !githubish_updater("ppa"))
}

@(test)
test_refresh_should_spawn :: proc(t: ^testing.T) {
    now: i64 = 1_000_000
    st := Refresh_State{}
    testing.expect(t, refresh_should_spawn(st, now), "missing next_eligible is due")
    st.next_eligible_unix = now + 100
    testing.expect(t, !refresh_should_spawn(st, now), "wait for next_eligible")
    testing.expect(t, refresh_should_spawn(st, now + 100))
    st.last_finish_unix = now + 100
    testing.expect(t, !refresh_should_spawn(st, now + 100), "min gap after finish")
    testing.expect(t, refresh_should_spawn(st, now + 100 + REFRESH_MIN_GAP_SECONDS))
}

@(test)
test_refresh_schedule_budget :: proc(t: ^testing.T) {
    now: i64 = 2_000_000
    idle: i64 = now + 123
    st := Refresh_State{github_window_start = now, github_shows_in_window = 0}
    refresh_schedule_after_chunk(&st, 5, 5, true, false, now, idle)
    testing.expect_value(t, st.github_shows_in_window, i64(5))
    testing.expect_value(t, st.next_eligible_unix, now + REFRESH_MIN_GAP_SECONDS)

    st.github_shows_in_window = GITHUB_SHOWS_PER_HOUR - 1
    refresh_schedule_after_chunk(&st, 5, 5, true, false, now, idle)
    testing.expect(t, st.next_eligible_unix == st.github_window_start + 3600)

    refresh_schedule_after_chunk(&st, 0, 0, true, false, now, idle)
    testing.expect_value(t, st.next_eligible_unix, now + REFRESH_FAIL_BACKOFF_SECONDS)

    refresh_schedule_after_chunk(&st, 1, 1, false, false, now, idle)
    testing.expect_value(t, st.phase, "idle")
    testing.expect_value(t, st.next_eligible_unix, idle)

    refresh_schedule_after_chunk(&st, 1, 1, true, true, now, idle)
    testing.expect_value(t, st.next_eligible_unix, now + 3600)
}
