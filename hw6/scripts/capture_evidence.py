#!/usr/bin/env python3
"""Verify the live lab and save its actual command and HTTP transcripts."""

from __future__ import annotations

import argparse
import json
import secrets
import shlex
import subprocess
import sys
import time
from contextlib import ExitStack, contextmanager
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


ROOT = Path(__file__).resolve().parents[1]
CONNECTION_ERRORS = (URLError, ConnectionError, TimeoutError)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def json_line(value) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(", ", ": "))


def format_schema(spaces: list[dict]) -> str:
    rendered = []
    for space in spaces:
        rendered.append(f"{space['name']} engine={space['engine']} count={space['count']}")
        fields = ", ".join(f"{field['name']} {field['type']}" for field in space["format"])
        rendered.append(f"  format ({fields})")
        for index in space["indexes"]:
            parts = ", ".join(f"{part['field']} {part['type']}" for part in index["parts"])
            rendered.append(f"  index {index['name']} unique={index['unique']} ({parts})")
    return "\n".join(rendered)


def wait_for(check, label: str, retry_errors=(RuntimeError, *CONNECTION_ERRORS)) -> None:
    deadline = time.monotonic() + 60
    while True:
        try:
            check()
            return
        except retry_errors as error:
            if time.monotonic() >= deadline:
                raise RuntimeError(f"{label} did not become ready: {error}") from error
            time.sleep(1)


class Recorder:
    def __init__(self, context: str | None, base_url: str, output: Path):
        self.docker = ["docker"]
        if context:
            self.docker.extend(["--context", context])
        self.docker.extend(["compose", "--ansi", "never"])
        self.base_url = base_url.rstrip("/")
        self.output = output
        self.output.mkdir(parents=True, exist_ok=True)

    def save(self, name: str, log: list[str]) -> None:
        path = self.output / f"{name}.log"
        path.write_text("\n\n".join(log).rstrip() + "\n", encoding="utf-8")
        print(path, flush=True)

    def compose(self, *args: str, log: list[str] | None = None) -> str:
        command = [*self.docker, *args]
        result = subprocess.run(
            command, cwd=ROOT, capture_output=True, encoding="utf-8", errors="replace",
            timeout=60,
        )
        rendered = "$ " + shlex.join(command)
        output = (result.stdout + result.stderr).strip()
        require(result.returncode == 0, f"{rendered}\n{output}")
        if log is not None:
            log.append(f"{rendered}\n{output}".rstrip())
        return result.stdout.strip()

    def part1(self, mode: str, log: list[str] | None = None) -> str:
        return self.compose(
            "exec", "-T", "part1", "tarantool", "/opt/lab/part1/client.lua", mode,
            log=log,
        )

    def request(
        self, method: str, path: str, expected: int | tuple[int, ...], *, body=None,
        log: list[str] | None = None,
    ):
        url = self.base_url + path
        payload = json_line(body).encode("utf-8") if body is not None else None
        headers = {"Accept": "application/json"}
        if payload is not None:
            headers["Content-Type"] = "application/json"
        request = Request(url, data=payload, headers=headers, method=method)
        try:
            response = urlopen(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            status = response.status
            reason = response.reason
            content_type = response.headers.get_content_type()
            raw = response.read().decode("utf-8")

        transcript = [f"> {method} {url}"]
        if payload is not None:
            transcript.append(f"> {payload.decode('utf-8')}")
        transcript.append(f"< HTTP {status} {reason}")
        if raw:
            transcript.append(f"< {raw.rstrip()}")
        entry = "\n".join(transcript)
        if log is not None:
            log.append(entry)
        statuses = (expected,) if isinstance(expected, int) else expected
        require(status in statuses, f"Expected HTTP {expected}:\n{entry}")
        if status == 204:
            require(not raw, f"Expected an empty response body:\n{entry}")
            return None

        require(content_type == "application/json", f"Expected JSON:\n{entry}")
        data = json.loads(raw)
        if status >= 400:
            require(isinstance(data, dict) and isinstance(data.get("error"), str)
                    and bool(data["error"]),
                    f"Expected an error message:\n{entry}")
        return data

    @contextmanager
    def cleanup_record(self, path: str):
        try:
            yield
        finally:
            failed = sys.exc_info()[0] is not None
            try:
                wait_for(lambda: self.request("GET", "/health", 200), "REST API")
                wait_for(lambda: self.request("DELETE", path, (204, 404)),
                         f"cleanup of {path}", retry_errors=CONNECTION_ERRORS)
            except Exception as error:
                if not failed:
                    raise
                print(f"Cleanup of {path} failed: {error}", file=sys.stderr)


def verify_part1(recorder: Recorder) -> None:
    connection = []
    recorder.compose("ps", "part1", log=connection)
    wait_for(lambda: recorder.part1("ping"), "Tarantool IPROTO")
    demo = []
    recorder.part1("demo", log=demo)
    command, *output = demo[0].splitlines()
    for filename, prefixes, preceding in (
        ("01_part1_connection", ("IPROTO",), connection),
        ("02_part1_schema", ("SCHEMA",), []),
        ("03_part1_crud", ("SEED", "CRUD"), []),
        ("04_part1_validation", ("VALIDATION",), []),
    ):
        matching = [line for line in output if line.startswith(prefixes)]
        require(bool(matching), f"Missing section {prefixes}:\n{demo[0]}")
        recorder.save(filename, [*preceding, "\n".join([command, *matching])])

    log = []
    before = recorder.part1("state", log=log)
    recorder.compose("restart", "part1", log=log)
    wait_for(lambda: recorder.part1("ping"), "Tarantool IPROTO")
    after = recorder.part1("state", log=log)
    require(before == after, "The persisted IPROTO data changed after restart")
    log.append("Verified: saved members and tools are identical after restart.")
    recorder.save("05_part1_restart", log)


def verify_schema(recorder: Recorder) -> None:
    log = []
    recorder.compose("ps", "part2", log=log)
    data = recorder.request("GET", "/schema", 200, log=log)
    spaces = {space["name"]: space for space in data["spaces"]}
    require({name: spaces[name]["engine"] for name in ("members", "tools", "loans")}
            == {"members": "memtx", "tools": "memtx", "loans": "vinyl"},
            "Unexpected application storage engines")
    require(sum(spaces[name]["count"] for name in ("members", "tools", "loans")) >= 20,
            "Fewer than 20 demo records")
    require(all(spaces[name]["format"] for name in ("members", "tools", "loans")),
            "Missing tuple format")
    require(all(any(index["name"] == "primary" and index["unique"]
                    for index in spaces[name]["indexes"])
                for name in ("members", "tools", "loans")), "Missing primary index")
    secondary = [index for space in spaces.values() for index in space["indexes"]
                 if index["name"] != "primary"]
    require(len(secondary) >= 2 and any(len(index["parts"]) > 1 for index in secondary),
            "Expected two secondary indexes, including a compound index")
    # Present the response's engine, format and index metadata as terminal rows.
    header = log[-1].splitlines()[:2]
    log[-1] = "\n".join([*header, "< JSON metadata:", format_schema(data["spaces"])])
    recorder.save("06_part2_schema", log)


def verify_crud(recorder: Recorder, collection: str, fields: dict, changes: dict) -> None:
    log = []
    identifier = secrets.randbelow(1_000_000_000) + 1_000_000_000
    path = f"/{collection}/{identifier}"
    recorder.request("GET", path, 404)
    original = {"id": identifier, **fields}
    updated = {"id": identifier, **changes}
    created = recorder.request("POST", f"/{collection}", 201, body=original, log=log)
    try:
        require(created == original, "POST returned different fields")
        require(recorder.request("GET", path, 200, log=log) == original,
                "GET did not return the inserted record")
        require(recorder.request("PUT", path, 200, body=changes, log=log) == updated,
                "PUT did not return the updated fields")
        require(recorder.request("GET", path, 200, log=log) == updated,
                "GET did not return the persisted update")
    finally:
        recorder.request("DELETE", path, 204, log=log)
    recorder.request("GET", path, 404, log=log)
    name = {
        "members": "07_part2_members_crud",
        "tools": "08_part2_tools_crud",
        "loans": "12_part2_loans_crud",
    }[collection]
    recorder.save(name, log)


def verify_queries(recorder: Recorder) -> None:
    log = []
    tools = recorder.request("GET", "/tools?category=woodworking&limit=2", 200, log=log)
    require([tool["id"] for tool in tools["items"]] == [101, 102],
            "Expected the first two woodworking tools in index order")
    related = recorder.request("GET", "/members/1/loans?limit=2", 200, log=log)
    require([loan["id"] for loan in related["items"]] == [1001, 1002],
            "Unexpected related loans")
    require(all(loan["member_id"] == 1 and loan["tool_id"] == loan["tool"]["id"]
                for loan in related["items"]), "The related tools do not match the loans")
    recorder.save("09_part2_filter_relations", log)


def verify_errors(recorder: Recorder) -> None:
    log = []
    identifier = secrets.randbelow(1_000_000_000) + 1_000_000_000
    loan_path = f"/loans/{identifier}"
    recorder.request("POST", "/members", 400, body={"id": identifier}, log=log)
    recorder.request("POST", "/members", 409, body={"id": 1, "name": "Duplicate"}, log=log)
    recorder.request("GET", f"/members/{identifier}", 404, log=log)
    recorder.request("GET", loan_path, 404)
    loan = {"id": identifier, "member_id": 1, "tool_id": 101, "days": 8}
    recorder.request("POST", "/loans", 404, body={**loan, "member_id": identifier}, log=log)
    recorder.request("POST", "/loans", 400, body=loan, log=log)
    recorder.request("GET", loan_path, 404, log=log)
    recorder.request("DELETE", "/members/1", 409, log=log)
    saved = recorder.request("GET", "/members/1", 200, log=log)
    require(saved["name"] != "Duplicate", "Duplicate POST overwrote the original member")
    recorder.save("10_part2_errors", log)


def verify_part2_restart(recorder: Recorder) -> None:
    log = []
    identifier = secrets.randbelow(1_000_000_000) + 1_000_000_000
    member_path = f"/members/{identifier}"
    loan_path = f"/loans/{identifier}"
    recorder.request("GET", member_path, 404)
    recorder.request("GET", loan_path, 404)
    with ExitStack() as cleanup:
        member = {"id": identifier, "name": "Restart check"}
        recorder.request("POST", "/members", 201, body=member, log=log)
        cleanup.enter_context(recorder.cleanup_record(member_path))
        loan = {"id": identifier, "member_id": identifier, "tool_id": 101, "days": 3}
        recorder.request("POST", "/loans", 201, body=loan, log=log)
        cleanup.enter_context(recorder.cleanup_record(loan_path))

        log.append("Before restart: members (memtx) and loans (vinyl)")
        before_member = recorder.request("GET", member_path, 200, log=log)
        before_loan = recorder.request("GET", loan_path, 200, log=log)
        before_seed = demo_state(recorder)
        recorder.compose("restart", "part2", log=log)
        wait_for(lambda: recorder.request("GET", "/health", 200), "REST API")
        log.append("After restart: members (memtx) and loans (vinyl)")
        after_member = recorder.request("GET", member_path, 200, log=log)
        after_loan = recorder.request("GET", loan_path, 200, log=log)
        after_seed = demo_state(recorder)
        require((after_member, after_loan) == (before_member, before_loan),
                "A memtx or vinyl record changed after restart")
        require(before_seed == after_seed, "Seed records or space counts changed after restart")
        log.append("Verified: both newly written records are identical after restart.")
        log.append("Verified: seeded tool 101, seeded loan 1001 and space counts are unchanged.")
    recorder.save("11_part2_restart", log)


def demo_state(recorder: Recorder) -> tuple:
    spaces = recorder.request("GET", "/schema", 200)["spaces"]
    counts = {space["name"]: space["count"] for space in spaces}
    tool = recorder.request("GET", "/tools/101", 200)
    loan = recorder.request("GET", "/loans/1001", 200)
    return counts, tool, loan


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--docker-context", help="Docker context for the lab")
    parser.add_argument("--base-url", default="http://127.0.0.1:8086")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "screenshots")
    args = parser.parse_args()

    recorder = Recorder(args.docker_context, args.base_url, args.output_dir)
    verify_part1(recorder)
    wait_for(lambda: recorder.request("GET", "/health", 200), "REST API")
    verify_schema(recorder)
    verify_crud(recorder, "members", {"name": "Demo member"}, {"name": "Updated member"})
    verify_crud(recorder, "tools", {"name": "Demo tool", "category": "demo", "loan_days": 5},
                {"name": "Updated tool", "category": "demo", "loan_days": 9})
    verify_queries(recorder)
    verify_errors(recorder)
    verify_part2_restart(recorder)
    verify_crud(recorder, "loans", {"member_id": 1, "tool_id": 101, "days": 3},
                {"member_id": 1, "tool_id": 102, "days": 4})


if __name__ == "__main__":
    main()
