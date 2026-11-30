"""Fail if a tracked path matches Talker's local-data ignore rules."""
import subprocess
import sys


def main() -> int:
    tracked = subprocess.run(["git", "ls-files", "-z"], check=True, capture_output=True)
    ignored = subprocess.run(
        ["git", "check-ignore", "--no-index", "--stdin", "-z"],
        input=tracked.stdout,
        capture_output=True,
    )
    if ignored.returncode not in (0, 1):
        print("Could not check Git paths against the ignore rules.", file=sys.stderr)
        return 2
    if ignored.stdout:
        print("Git tracks files that match local-data or generated-file rules.", file=sys.stderr)
        print("Review 'git ls-files -ci --exclude-standard' locally.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
