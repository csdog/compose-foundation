#!/usr/bin/env python3
"""Report GitHub merge targets, current-commit reviews and checks without changing PRs."""

import argparse
import json
import re
import subprocess


PULL_REQUEST = """
  number
  state
  isDraft
  baseRefName
  baseRef { target { oid } }
  headRefOid
  potentialMergeCommit { oid parents(first: 2) { nodes { oid } } }
  mergeStateStatus
  reviewDecision
  reviews(last: 50, states: [APPROVED, CHANGES_REQUESTED]) {
    nodes { state author { login } commit { oid } url submittedAt }
    pageInfo { hasPreviousPage }
  }
  commits(last: 1) {
    nodes { commit { oid statusCheckRollup { contexts(first: 100) {
      nodes {
        ... on CheckRun { name status conclusion detailsUrl }
        ... on StatusContext { context state targetUrl }
      }
      pageInfo { hasNextPage }
    } } } }
  }
"""


def pull_requests(repository, numbers):
    owner, name = repository.split("/", 1)
    fields = "\n".join(f"pr{number}: pullRequest(number: {number}) {{ {PULL_REQUEST} }}" for number in numbers)
    query = (
        "query($owner: String!, $name: String!) {"
        " repository(owner: $owner, name: $name) { " + fields + " } }"
    )
    raw = subprocess.check_output(
        ["gh", "api", "graphql", "-f", f"query={query}", "-f", f"owner={owner}", "-f", f"name={name}"],
        text=True,
    )
    data = json.loads(raw)["data"]["repository"]
    return [data[f"pr{number}"] for number in numbers]


def summarize(pr):
    head = pr["headRefOid"]
    base = ((pr["baseRef"] or {}).get("target") or {}).get("oid")
    merge = pr["potentialMergeCommit"]
    parents = [parent["oid"] for parent in merge["parents"]["nodes"]] if merge else []
    reviews = pr["reviews"]
    decisions = []
    for review in reviews["nodes"]:
        if (review["commit"] or {}).get("oid") == head:
            decisions.append({
                "state": review["state"],
                "reviewer": (review["author"] or {}).get("login"),
                "url": review["url"],
                "submittedAt": review["submittedAt"],
            })
    commits = pr["commits"]["nodes"]
    check_commit = commits[0]["commit"] if commits else None
    rollup = check_commit["statusCheckRollup"] if check_commit else None
    contexts = rollup["contexts"] if rollup else None
    checks = []
    check_links = []
    if contexts:
        for check in contexts["nodes"]:
            outcome = check.get("conclusion") or check.get("state") or check.get("status")
            if outcome not in {"SUCCESS", "SKIPPED", "NEUTRAL"}:
                name = check.get("name", check.get("context"))
                checks.append([name, outcome])
                url = check.get("detailsUrl") or check.get("targetUrl")
                if url:
                    check_links.append({"name": name, "outcome": outcome, "url": url})
    return {
        "pr": pr["number"],
        "state": pr["state"],
        "draft": pr["isDraft"],
        "head": head,
        "base": base,
        "baseBranch": pr["baseRefName"],
        "mergeTestCommit": merge["oid"] if merge else None,
        "mergeTestMatchesCurrentRefs": parents == [base, head] if base and merge else None,
        "mergeState": pr["mergeStateStatus"],
        "githubReviewDecision": pr["reviewDecision"],
        "decisionsOnCurrentHead": decisions,
        "checkRollupCommit": check_commit["oid"] if check_commit else None,
        "checksOutsideSuccess": checks,
        "checkLinksOutsideSuccess": check_links,
        "checkCount": len(contexts["nodes"]) if contexts else 0,
        "reviewHistoryTruncated": reviews["pageInfo"]["hasPreviousPage"],
        "checksTruncated": contexts["pageInfo"]["hasNextPage"] if contexts else False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pull_requests", type=int, nargs="+")
    parser.add_argument("--repo", default="csdog/compose-foundation")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", args.repo):
        parser.error("--repo must use the owner/repository form")
    if any(number < 1 for number in args.pull_requests):
        parser.error("pull request numbers must be positive")
    numbers = list(dict.fromkeys(args.pull_requests))
    for start in range(0, len(numbers), 10):
        batch = numbers[start:start + 10]
        for number, pr in zip(batch, pull_requests(args.repo, batch)):
            if pr is None:
                raise SystemExit(f"Pull request #{number} was not found")
            print(json.dumps(summarize(pr), ensure_ascii=False))


if __name__ == "__main__":
    main()
