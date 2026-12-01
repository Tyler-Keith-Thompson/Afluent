#!/usr/bin/env python3
"""The owner's libraries, found on GitHub and handed to every Claude Code session as it starts.

`.claude/settings.json` runs this as a SessionStart hook (`--hook`), and what it prints joins the
session's context, so an agent in any project knows every library without anyone listing them. A
library is a repository of OWNER that:

  * is neither a fork nor archived;
  * has a Package.swift whose package takes the repository's name and offers `.library` products;
  * has a release tag;
  * is a library by its template stamp (`.template.json` says `"type": "library"`), or has none.

So a new library appears in every session once its repository has a release, an app or server
never does (its stamp says so), and nor does a repository that only holds a package by another
name. Each line gives the library's README opening, its status (0.x or 1.x, private, work in
progress) and its products as `"<identity>/<Product>"`.

The answer is cached for CACHE_HOURS in `$XDG_CACHE_HOME/building-blocks` (else `~/.cache`). When
GitHub can't be asked (no gh, not signed in, offline), the hook prints the cached list however old,
or nothing: it never fails a session. Without `--hook` it prints the list fresh and fails loudly.
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time

OWNER = "Tyler-Keith-Thompson"
CACHE_HOURS = 6
# How long the hook waits for GitHub before it falls back to the cache.
GH_TIMEOUT = 10
# Products a line names before it says how many more there are.
SHOWN_PRODUCTS = 4

QUERY = """
query($owner: String!, $after: String) {
  repositoryOwner(login: $owner) {
    repositories(first: 100, after: $after, isFork: false, ownerAffiliations: OWNER) {
      pageInfo { hasNextPage endCursor }
      nodes {
        name url description visibility isArchived
        stamp: object(expression: "HEAD:.template.json") { ... on Blob { text } }
        readme: object(expression: "HEAD:README.md") { ... on Blob { text } }
        manifest: object(expression: "HEAD:Package.swift") { ... on Blob { text } }
        refs(refPrefix: "refs/tags/", first: 1, orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) { nodes { name } }
      }
    }
  }
}
"""

HEADER = (
    "The owner's own libraries, found on GitHub (scripts/building_blocks.py). Use one before writing the same "
    "thing by hand or adding a third-party package; docs/agents/building-blocks.md says how to depend on one. "
    "0.x libraries take `minor:` in PACKAGES; a private one is only for private projects.\n"
)


class DiscoveryError(Exception):
    """Why GitHub couldn't be asked, for the person running the script."""


def repositories():
    """Every repository node of OWNER that the query returns, across pages."""
    if shutil.which("gh") is None:
        raise DiscoveryError("needs gh (https://cli.github.com), signed in with `gh auth login`")
    nodes, after = [], None
    while True:
        arguments = ["gh", "api", "graphql", "-f", f"query={QUERY}", "-f", f"owner={OWNER}"]
        if after:
            arguments += ["-f", f"after={after}"]
        try:
            result = subprocess.run(arguments, capture_output=True, text=True, timeout=GH_TIMEOUT)
        except subprocess.TimeoutExpired:
            raise DiscoveryError(f"gh api graphql took longer than {GH_TIMEOUT} s") from None
        if result.returncode != 0:
            raise DiscoveryError(f"gh api graphql failed: {result.stderr.strip() or 'no message'}")
        page = json.loads(result.stdout)["data"]["repositoryOwner"]["repositories"]
        nodes += page["nodes"]
        if not page["pageInfo"]["hasNextPage"]:
            return nodes
        after = page["pageInfo"]["endCursor"]


def text(node, field):
    return (node.get(field) or {}).get("text") or ""


def products(node):
    return re.findall(r'\.library\(\s*name:\s*"([^"]+)"', text(node, "manifest"))


def is_library(node):
    if node["isArchived"] or not node["refs"]["nodes"] or not products(node):
        return False
    package = re.search(r'Package\(\s*name:\s*"([^"]+)"', text(node, "manifest"))
    if package is None or package.group(1) != node["name"]:
        return False
    try:
        stamp = json.loads(text(node, "stamp") or "{}")
    except json.JSONDecodeError:
        return False
    return stamp.get("type", "library") == "library"


def plain(markdown):
    """`markdown` as one line of prose: links and images reduced to their text, bold and whitespace
    collapsed."""
    markdown = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", markdown)
    markdown = re.sub(r"\*\*|__", "", markdown)
    return re.sub(r"\s+", " ", markdown).strip()


def summary(readme):
    """The first sentence of the README's first paragraph of prose. Headings, quotes, badges, HTML,
    tables, code, lists, a line of links and a paragraph introducing what follows (ending in a colon)
    are passed over."""
    for paragraph in re.split(r"\n\s*\n", readme):
        stripped = paragraph.strip()
        if (not stripped or stripped[0] in "#>!<|" or stripped.startswith("```") or stripped.endswith(":")
                or any(re.match(r"\s*([-*+]|\d+\.)\s", line) for line in stripped.splitlines())):
            continue
        if len(re.sub(r"!?\[[^\]]*\]\([^)]*\)", "", stripped).strip(" ,·|")) < 40:
            continue
        return re.split(r"(?<=[.!?])\s+(?=[A-Z`])", plain(stripped))[0]
    return ""


def status(node):
    major = re.match(r"v?(\d+)\.", node["refs"]["nodes"][0]["name"])
    parts = [f"{major.group(1)}.x" if major else "unversioned"]
    if node["visibility"] != "PUBLIC":
        parts.append("private")
    if re.search(r"\[!warning\][^\n]*\n>[^\n]*work in progress", text(node, "readme")[:1000], re.I):
        parts.append("work in progress")
    return ", ".join(parts)


def line(node):
    identity = node["name"].lower()
    names = sorted(products(node), key=lambda name: name != node["name"])
    shown = ", ".join(f"{identity}/{name}" for name in names[:SHOWN_PRODUCTS])
    more = len(names) - SHOWN_PRODUCTS
    what = summary(text(node, "readme")) or plain(node.get("description") or "")
    return (f"- {node['name']} ({node['url']}; {status(node)}): {what} "
            f"Products: {shown}{f' and {more} more' if more > 0 else ''}.")


def listing(nodes):
    libraries = sorted(filter(is_library, nodes), key=lambda node: node["name"].lower())
    return HEADER + "".join(line(node) + "\n" for node in libraries)


def cache_file():
    root = pathlib.Path(os.environ.get("XDG_CACHE_HOME") or pathlib.Path.home() / ".cache")
    return root / "building-blocks" / f"{OWNER}.txt"


def hook():
    """The listing for a starting session: the cache while it is fresh, else GitHub's answer (which
    refreshes the cache), else the cache however old, else nothing."""
    cache = cache_file()
    if cache.is_file() and time.time() - cache.stat().st_mtime < CACHE_HOURS * 3600:
        return cache.read_text()
    try:
        fresh = listing(repositories())
    except (DiscoveryError, json.JSONDecodeError, KeyError, TypeError):
        return cache.read_text() if cache.is_file() else ""
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(fresh)
    return fresh


def main(arguments):
    if arguments == ["--hook"]:
        sys.stdout.write(hook())
        return 0
    if arguments:
        print("usage: building_blocks.py [--hook]", file=sys.stderr)
        return 2
    try:
        sys.stdout.write(listing(repositories()))
    except DiscoveryError as error:
        print(f"building_blocks.py {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
