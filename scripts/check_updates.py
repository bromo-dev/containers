"""Check released artifacts. Only --apply may update GitHub or notify Feishu."""

import argparse
import base64
import hashlib
import json
import os
import re
import sys
from dataclasses import dataclass
from datetime import date, datetime
from http.client import HTTPException
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import quote, urlencode
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

import notify_feishu

BAKE = "docker-bake.hcl"
BROMO = "bromo-dev/bromo-otel-extensions"
VERSION = r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)"


@dataclass(frozen=True)
class Component:
    key: str
    name: str
    variable: str
    repo: str
    prefix: str
    filename: str
    checksums: str = "SHA256SUMS"


COMPONENTS = (
    Component("java-agent", "OpenTelemetry Java Agent", "AGENT",
              "open-telemetry/opentelemetry-java-instrumentation", "v",
              "opentelemetry-javaagent.jar", "checksums.txt"),
    Component("java-extension", "Bromo Java Extension", "EXTENSION", BROMO,
              "java/v", "bromo-otel-java-extension-{}.jar"),
    Component("python-extension", "Bromo Python Extension", "PYTHON_EXTENSION", BROMO,
              "python/v", "bromo_otel_python_extension-{}-py3-none-any.whl"),
)


def api(path, method="GET", data=None):
    token = os.environ.get("GH_TOKEN")
    headers = {"Accept": "application/vnd.github+json", "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    payload = None if data is None else json.dumps(data).encode()
    request = Request("https://api.github.com/repos/" + path, payload, headers, method=method)
    with urlopen(request, timeout=30) as response:
        return json.load(response)


def releases(repo):
    result = []
    page = 1
    while True:
        items = api(f"{repo}/releases?per_page=100&page={page}")
        result.extend(items)
        if len(items) < 100:
            return result
        page += 1


def version(value):
    if not re.fullmatch(VERSION, value):
        raise ValueError("Invalid version")
    return tuple(map(int, value.split(".")))


def latest(component, items):
    stable = {}
    for item in items:
        tag = item["tag_name"]
        if (not item["draft"] and not item["prerelease"]
                and re.fullmatch(re.escape(component.prefix) + VERSION, tag)):
            stable[tag[len(component.prefix):]] = item
    target = max(stable, key=version)
    return target, stable[target]


def verified_digest(component, target, release):
    filename = component.filename.format(target)
    uploaded = {a["name"] for a in release["assets"] if a["state"] == "uploaded"}
    if not {filename, component.checksums} <= uploaded:
        raise ValueError("Incomplete release")
    tag = quote(component.prefix + target, safe="")
    base = f"https://github.com/{component.repo}/releases/download/{tag}/"
    with urlopen(base + component.checksums, timeout=30) as response:
        hashes = re.findall(r"^([a-fA-F0-9]{64})[ \t]+\*?" + re.escape(filename) + r"\r?$",
                            response.read().decode(), re.MULTILINE)
    if len(hashes) != 1:
        raise ValueError("Missing or ambiguous artifact checksum")
    digest = hashlib.sha256()
    with urlopen(base + filename, timeout=60) as response:
        for chunk in iter(lambda: response.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != hashes[0].lower():
        raise ValueError("Artifact checksum mismatch")
    return digest.hexdigest()


def pin(text, key, replacement=None):
    pattern = rf'(?m)^variable "{key}"\s*\{{\s*default\s*=\s*"([^"]+)"\s*\}}'
    match, = re.finditer(pattern, text)
    if replacement is None:
        return match[1]
    return text[:match.start(1)] + replacement + text[match.end(1):]


def update(text, component, target, digest):
    text = pin(text, component.variable + "_VERSION", target)
    return pin(text, component.variable + "_SHA256", digest)


def ensure_pr(repo, component, current, target, digest, release_url):
    # A baseline-specific branch remains unique even when merged branches are retained.
    branch = f"deps/otel-{component.key}-from-{current}"
    query = urlencode({"head": repo.split("/")[0] + ":" + branch, "base": "main", "state": "all"})
    pulls = api(f"{repo}/pulls?{query}")
    pr = next((p for p in pulls if p["state"] == "open"), None)
    if pulls and not pr:
        # Respect a deliberately closed PR, but allow a later version to be proposed.
        if any(p.get("merged_at") or p["title"].endswith(" to " + target) for p in pulls):
            return None
    ref = quote(branch, safe="/")
    try:
        api(f"{repo}/git/ref/heads/{ref}")
    except HTTPError as error:
        if error.code != 404 or pr:
            raise
        sha = api(f"{repo}/git/ref/heads/main")["object"]["sha"]
        api(f"{repo}/git/refs", "POST", {"ref": "refs/heads/" + branch, "sha": sha})
    file = api(f"{repo}/contents/{BAKE}?ref={ref}")
    text = base64.b64decode(file["content"]).decode()
    old = pin(text, component.variable + "_VERSION")
    if version(old) > version(target):
        raise ValueError("Refusing to downgrade an existing branch")
    updated = update(text, component, target, digest)
    title = f"chore(deps): upgrade {component.name} from {current} to {target}"
    if text != updated:
        api(f"{repo}/contents/{BAKE}", "PUT", {
            "branch": branch, "sha": file["sha"], "message": title,
            "content": base64.b64encode(updated.encode()).decode()})
    body = (f"Update {component.name} from `{current}` to `{target}`.\n\n"
            f"[Release notes]({release_url}) · Verified SHA-256: `{digest}`\n\n"
            "Review the image smoke tests and vulnerability scan before merging.")
    if not pr:
        return api(f"{repo}/pulls", "POST", {"head": branch, "base": "main", "title": title, "body": body})
    # Recover if a previous run committed the new pins but failed to refresh the PR.
    if text != updated or (pr["title"] != title and digest not in (pr.get("body") or "")):
        return api(f"{repo}/pulls/{pr['number']}", "PATCH", {"title": title, "body": body})
    return pr


def notify_pr(repo, pr, component, current, target, release_url, today):
    number = pr["number"]
    url = f"https://github.com/{repo}/pull/{number}"
    sha = pr["head"]["sha"]
    runs = api(f"{repo}/actions/workflows/images.yml/runs?event=pull_request&head_sha={sha}")
    run = next(iter(runs["workflow_runs"]), {})
    failed = run.get("conclusion") in {"failure", "timed_out", "action_required"}
    prefix = f"<!-- feishu-notified:{today}:{component.key}:{target}"
    review = prefix + ":review -->"
    failure = prefix + ":ci-failed -->"
    body = pr.get("body") or ""
    # A failed build takes the place of the daily review reminder.
    if failure in body or (not failed and review in body):
        return
    title = "镜像构建检查失败" if failed else "OpenTelemetry 组件升级待审核"
    message = f"{repo} · PR #{number}\n{component.name}   {current} → {target}\nSHA256 校验通过"
    links = [("查看 PR", url), ("查看 Release", release_url), ("查看 CI", url + "/checks")]
    notify_feishu.send(notify_feishu.card(title, message, links, failed))
    # Replace yesterday's markers only after Feishu accepts the card.
    body = re.sub(r"\n*<!-- feishu-notified:[^>]+ -->", "", body)
    markers = [review, failure] if failed else [review]
    api(f"{repo}/pulls/{number}", "PATCH", {"body": body + "\n\n" + "\n".join(markers)})


def is_workday(day, calendar):
    """Explicit holiday and makeup-day entries override the regular workweek."""
    if calendar["year"] != day.year or not calendar["days"]:
        raise ValueError("Missing calendar for the current year")
    overrides = {}
    for item in calendar["days"]:
        when = date.fromisoformat(item["date"])
        if not isinstance(item["isOffDay"], bool) or when in overrides:
            raise ValueError("Invalid calendar entry")
        overrides[when] = not item["isOffDay"]
    return overrides.get(day, day.weekday() < 5)


def notifications_allowed(day):
    """Refresh once per Shanghai day and fall back to the same year's last valid data."""
    path = Path(os.environ["RUNNER_TEMP"]) / f"holiday-cn-{day.year}.json"
    cached = None
    if path.exists():
        try:
            data = json.loads(path.read_text())
            cached = is_workday(day, data["calendar"])
            if data["fetched"] == day.isoformat():
                return cached
        except (OSError, ValueError, KeyError, TypeError):
            print("::warning::Ignoring invalid holiday cache")
            cached = None
    url = f"https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/{day.year}.json"
    try:
        with urlopen(url, timeout=10) as response:
            calendar = json.load(response)
        allowed = is_workday(day, calendar)
    except (OSError, HTTPException, ValueError, KeyError, TypeError) as error:
        fallback = "using cached calendar" if cached is not None else "suppressing Feishu notifications"
        print(f"::warning::Holiday calendar unavailable ({type(error).__name__}), {fallback}")
        return bool(cached)
    try:
        path.write_text(json.dumps({"fetched": day.isoformat(), "calendar": calendar}))
    except OSError:
        print("::warning::Could not cache holiday calendar")
    return allowed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    apply = parser.parse_args().apply
    repo = os.getenv("GITHUB_REPOSITORY", "bromo-dev/containers")
    if apply and (os.getenv("GITHUB_REF") != "refs/heads/main" or not os.getenv("GH_TOKEN")):
        parser.error("--apply requires a token and the main branch")
    day = datetime.now(ZoneInfo("Asia/Shanghai")).date()
    today = day.isoformat()
    notify = apply and notifications_allowed(day)
    if apply and not notify:
        print(f"Feishu notifications disabled for {today}. Release checks and PR updates continue.")
    bake = Path(BAKE).read_text()
    cache = {}
    failed = False
    for c in COMPONENTS:
        stage = "版本检测"
        try:
            current = pin(bake, c.variable + "_VERSION")
            if c.repo not in cache:
                cache[c.repo] = releases(c.repo)
            target, release = latest(c, cache[c.repo])
            print(f"{c.name}: pinned {current}, latest {target}", flush=True)
            if version(target) <= version(current):
                continue
            stage = "发布产物校验"
            digest = verified_digest(c, target, release)
            print(f"Verified {c.filename.format(target)}: {digest}")
            if not apply:
                continue
            stage = "更新 PR"
            url = f"https://github.com/{c.repo}/releases/tag/{c.prefix}{target}"
            pr = ensure_pr(repo, c, current, target, digest, url)
            if pr and notify:
                stage = "CI 状态或通知标记同步"
                notify_pr(repo, pr, c, current, target, url, today)
        except Exception as error:
            failed = True
            print(f"::error::{c.name} / {stage}: {type(error).__name__}", file=sys.stderr)
            if notify and not isinstance(error, notify_feishu.DeliveryError):
                try:
                    notify_error(repo, today, c, stage)
                except Exception as delivery:
                    print(f"::error::Alert failed: {type(delivery).__name__}", file=sys.stderr)
    return int(failed)


def notify_error(repo, today, component, stage):
    # Pre-PR failures have no PR body. The workflow restores this day's failure keys.
    path = Path(os.environ["RUNNER_TEMP"]) / "otel-alerts"
    key = f"{today}:{component.key}:{stage}"
    if path.exists() and key in path.read_text().splitlines():
        return
    url = f"https://github.com/{repo}/actions/runs/{os.environ['GITHUB_RUN_ID']}"
    notify_feishu.send(notify_feishu.card("OpenTelemetry 升级检测异常",
                       f"{repo}\n{component.name} · {stage}失败", [("查看工作流", url)], True))
    with path.open("a") as output:
        print(key, file=output)
    if "GITHUB_OUTPUT" in os.environ:
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print("alerted=true", file=output)


if __name__ == "__main__":
    sys.exit(main())
