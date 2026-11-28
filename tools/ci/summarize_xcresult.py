#!/usr/bin/env python3
import json
import subprocess
import sys


def main() -> int:
    bundle_path = sys.argv[1]

    try:
        raw = subprocess.check_output(
            [
                "xcrun",
                "xcresulttool",
                "get",
                "test-results",
                "summary",
                "--path",
                bundle_path,
            ],
            text=True,
        )
    except subprocess.CalledProcessError as exc:
        print("## Test Results")
        print("")
        print(f"Could not read `{bundle_path}`: exit code {exc.returncode}")
        return 0

    data = json.loads(raw)
    total = data.get("totalTestCount", 0)
    passed = data.get("passedTests", 0)
    failed = data.get("failedTests", 0)
    skipped = data.get("skippedTests", 0)

    print("## Test Results")
    print("")
    print(f"- Total tests: {total}")
    print(f"- Passed tests: {passed}")
    print(f"- Failed tests: {failed}")
    if skipped:
        print(f"- Skipped tests: {skipped}")
    print("")

    failures = data.get("testFailures", [])
    if not failures:
        print("All tests passed.")
        return 0

    print("### Failures")
    print("")
    for failure in failures:
        test_name = failure.get("testName", "Unknown test")
        target_name = failure.get("targetName", "")
        label = f"{target_name}/{test_name}" if target_name else test_name
        message = failure.get("failureText", "No message")
        print(f"- `{label}`")
        print(f"  {message}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
