"""Minimal JUnit output. Case names come from the runner, never from the device or spec."""
from contextlib import nullcontext
import os
from pathlib import Path
import time
import xml.etree.ElementTree as ET


def options(parser):
    parser.add_argument("--junit", type=Path, help="new private JUnit XML file, never overwritten")
    parser.add_argument("--skip", action="store_true", help="mark the whole plan skipped without launching anything")


def private_output(path):
    if path is None:
        return nullcontext()
    return open(path, "x", encoding="utf-8", opener=lambda p, flags: os.open(p, flags, 0o600))


class Results:
    """Record a sequential fail-fast run. An unexecuted case can never pass."""
    def __init__(self, suite, plan):
        self.xml = ET.Element("testsuite", name=suite)
        self.cases = [ET.SubElement(self.xml, "testcase", classname=f"{suite}.{mode}",
                                    name=f"round-{number}.step-{step}", time="0.000")
                      for mode, number, step in plan]
        self.count = self.code = 0
        self.seconds = 0.0
        self.started = time.monotonic()

    def record(self, status="pass", duration=None):
        now = time.monotonic()
        elapsed = now - self.started if duration is None else duration
        self.started = now
        self.seconds += elapsed
        case = self.cases[self.count]
        case.set("time", f"{elapsed:.3f}")
        self.count += 1
        if status == "failure":
            self.code = 1
            ET.SubElement(case, "failure", type="assertion", message="check failed")
        elif status == "error":
            self.code = 2
            ET.SubElement(case, "error", type="infrastructure", message="run interrupted")
        elif status != "pass":
            raise ValueError("Invalid result")

    def finish(self, output, skip=False):
        if not skip and not self.code and self.count < len(self.cases):
            self.record("error")
        for case in self.cases[self.count:]:
            ET.SubElement(case, "skipped", message="explicit skip" if skip else "previous check stopped run")
        self.xml.set("time", f"{self.seconds:.3f}")
        self.xml.set("tests", str(len(self.cases)))
        for attr, tag in (("failures", "failure"), ("errors", "error"), ("skipped", "skipped")):
            self.xml.set(attr, str(len(self.xml.findall("testcase/" + tag))))
        if output:
            ET.ElementTree(self.xml).write(output, encoding="unicode", xml_declaration=True)
        return self.code
