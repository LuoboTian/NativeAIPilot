"""Extract one Objective-C service from Clang's filtered AST dump."""
import re
import sys

service = sys.argv[1]
active = False
found = 0
method = None
for line in sys.stdin:
    if line.startswith("Dumping "):
        active = line.strip() == f"Dumping {service}:"
        found += int(active)
        method = None
    if not active:
        continue
    if "ObjCMethodDecl " in line:
        method = re.search(r" - nap_(\w+):completion: 'void'$", line)
        params = []
    elif "ParmVarDecl " in line and method:
        params.append(line.split("'")[1].replace(" _Nonnull", ""))
    elif 'AnnotateAttr ' in line and '"nap|' in line:
        if not method or params != ["NAPFields *", "NAPCompletion"]:
            sys.exit(f"{service}: expected - (void)nap_name:(NAPFields *)input completion:(NAPCompletion)finish")
        print(method[1] + "|" + line.strip().split('"nap|', 1)[1][:-1])
if found != 1:
    sys.exit(f"expected one declaration of {service}, got {found}")
