"""Convert restricted method annotations into the shared version-one contract."""
import json
import sys

def fields(names):
    keys = names.split(",") if names else []
    if len(keys) != len(set(keys)):
        sys.exit("duplicate field in " + names)
    return dict.fromkeys(keys, "string")

actions = []
for line in sys.stdin:
    parts = line.rstrip("\n").split("|")
    if len(parts) != 6:
        sys.exit("expected binding|id|title|inputs|outputs|sources")
    binding, name, title, inputs, outputs, sources = parts
    actions.append(dict(id=name, version=1, title=title, binding=binding,
                        effect="read", sources=sources.split(","),
                        input=fields(inputs), output=fields(outputs)))
if not actions:
    sys.exit("no annotated capabilities found")
json.dump(dict(specVersion=1, capabilities=actions), sys.stdout, ensure_ascii=False, sort_keys=True, indent=2)
