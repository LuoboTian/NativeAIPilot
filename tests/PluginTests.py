"""Compare the Swift plugin with the reference generator and exercise failure paths."""
import json
import pathlib
import re
import subprocess
import sys

build = pathlib.Path(sys.argv[1])
out = build / 'plugin fixture.generated.swift'
source = pathlib.Path('tests/SwiftShipment.swift').read_text()
fixture = build / 'Test Service.swift'


def generate(text, error=None):
    fixture.write_text(text)
    result = subprocess.run(['bash', 'tools/swift-plugin/run.sh', 'tools/swift-plugin/Generate.swift',
                             str(out), str(fixture)], capture_output=True, text=True)
    if error:
        assert result.returncode and error in result.stderr, result.stderr
        return
    assert result.returncode == 0, result.stderr
    return out.read_text()


def catalog(swift):
    literal = re.search(r'let json = Data\((.*)\.utf8\)', swift).group(1)
    return json.loads(json.loads(literal))


first = generate(source)
assert first == generate(source)
tool, = json.loads((build / 'tools.json').read_text())
del tool['outputSchema']
assert catalog(first) == [{'capabilityID': 'shipment.lookup', 'version': 1,
                           'effect': 'read', 'definition': tool}]
assert 'NAP_shipment_lookup_Intent' in first and '.requiresAuthentication' in first
assert 'AppShortcutsProvider' in first and 'service.nap_lookupShipment' in first
local = generate(source.replace('app,ai,appIntent', 'app').replace('shipment.lookup', 'private.status'))
assert not catalog(local) and 'AppIntent' not in local and 'shipment.lookup' not in local
assert 'private.status' in local
generate(source.replace('keyword,period', 'keyword,keyword'), 'duplicate field')
generate(source.replace('app,ai,appIntent', 'ai'), 'sources')
generate(source.replace('func nap_', 'static func nap_'), 'instance func')
generate(source.replace('class SwiftShipment', 'struct SwiftShipment'), 'top-level class')
generate(source.replace('/// @NAP', '// @NAP'), 'no /// @NAP')
generate(source + source.replace('SwiftShipment', 'Other').replace('shipment.lookup', 'shipment_lookup'),
         'colliding capability IDs')
print('Plugin declaration, catalog, intent, removal and rejection tests passed')
