#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$tmp/Assertions.swift" <<'PY'
from pathlib import Path
import re, sys
paths = sorted(Path('Tests/PetsRuntimeTests').glob('*.swift'))
paths += sorted(Path('Tests/PetsTelemetryTests').glob('*.swift'))
assert len(paths) == 2
bodies, calls = [], []
for p in paths:
    text = p.read_text().replace('import XCTest', 'import Foundation')
    text = text.replace('@testable import PixelDuet', '')
    text = text.replace(': XCTestCase', '')
    name = re.search(r'final class (\w+)', text).group(1)
    funcs = re.findall(r'func (test\w+)\(', text)
    assert funcs
    bodies.append(text)
    calls += [f'        {name}().{test}()\n        print("PASS {test}")' for test in funcs]
Path(sys.argv[1]).write_text('''
import Foundation
private func XCTAssertTrue(_ value: Bool, _ message: String = "") { precondition(value, message) }
private func XCTAssertFalse(_ value: Bool) { precondition(!value) }
private func XCTAssertNil<T>(_ value: T?) { precondition(value == nil) }
private func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a == b, "\\(a) != \\(b)") }
private func XCTAssertEqual(_ a: Double, _ b: Double, accuracy: Double) { precondition(abs(a-b) <= accuracy) }
private func XCTAssertNotEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a != b) }
private func XCTAssertGreaterThan<T: Comparable>(_ a: T, _ b: T) { precondition(a > b) }
private func XCTAssertGreaterThanOrEqual<T: Comparable>(_ a: T, _ b: T) { precondition(a >= b) }
private func XCTAssertLessThan<T: Comparable>(_ a: T, _ b: T) { precondition(a < b) }
''' + '\n'.join(bodies) + '\n@main struct Checks {\n    static func main() {\n' + '\n'.join(calls) + '\n    }\n}\n')
PY
# The entry point is excluded; this exercises the same test methods without XCTest.
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(find Sources/PixelDuet -name '*.swift' ! -name main.swift | sort)
swiftc -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${sources[@]}" "$tmp/Assertions.swift" -o "$tmp/assertions"
"$tmp/assertions"
