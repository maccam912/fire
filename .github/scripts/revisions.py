"""Map all new commits to stable version codes, including on a workflow retry."""
import json
import os
from pathlib import Path
import subprocess


def revisions(event, head):
    if "before" not in event:  # Manual dispatch
        return [head]

    before = event["before"]
    if before == "0" * 40:
        if event["ref"] != "refs/heads/" + event["repository"]["default_branch"]:
            # A new branch can share years of history with the default branch.
            # Its push event identifies the new commits, unlike rev-list HEAD.
            return [c["id"] for c in event["commits"] if c["id"] != head] + [head]
        refs = head
    else:
        # An old tip may be unreachable following a force push.
        if subprocess.run(["git", "cat-file", "-e", before]).returncode:
            subprocess.run(["git", "fetch", "--no-tags", "origin", before], check=True)
        refs = f"{before}..{head}"
    return subprocess.check_output(
        ["git", "rev-list", "--reverse", "--topo-order", refs], text=True
    ).splitlines() or [head]


if __name__ == "__main__":
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    commits = revisions(event, os.environ["GITHUB_SHA"])
    if len(commits) > 256:
        raise SystemExit("Push exceeds GitHub's limit of 256 matrix jobs")
    base = int(os.environ["GITHUB_RUN_NUMBER"]) * 1000
    items = [{"sha": sha, "code": base + i} for i, sha in enumerate(commits, 1)]
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("matrix=" + json.dumps({"include": items}), file=output)
