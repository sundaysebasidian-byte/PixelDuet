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
assert paths, "No Swift test sources found"
bodies, calls = [], []
for p in paths:
    text = p.read_text().replace('import XCTest', 'import Foundation')
    text = text.replace('@testable import PixelDuet', '')
    text = text.replace(': XCTestCase', '')
    pattern = r'(?m)^\s*final class (\w+)'
    test_case = re.search(pattern, text)
    if not test_case:  # Keep shared helpers, but never silently skip a test method.
        if re.search(r'(?m)^\s*func test\w+\(', text):
            raise ValueError(f'Test outside a discoverable class: {p}')
        bodies.append(text)
        continue
    if len(re.findall(pattern, text)) != 1:
        raise ValueError(f'Use one test case per source file: {p}')
    name = test_case.group(1)
    funcs = re.findall(r'(?m)^\s*func (test\w+)\(\s*\)\s*\{', text)
    declared = re.findall(r'(?m)^\s*func (test\w+)\(', text)
    if not funcs or funcs != declared:
        raise ValueError(f'Unsupported test signature in CLT fallback: {p}')
    bodies.append(text)
    calls += [f'        {name}().{test}()\n        print("PASS {test}")' for test in funcs]
assert calls, 'No runnable Swift tests found'
Path(sys.argv[1]).write_text('''
import Foundation
private func XCTAssertTrue(_ value: Bool, _ message: String = "") { precondition(value, message) }
private func XCTAssertFalse(_ value: Bool) { precondition(!value) }
private func XCTAssertNil<T>(_ value: T?, _ message: String = "") { precondition(value == nil) }
private func XCTAssertNotNil<T>(_ value: T?) { precondition(value != nil) }
private func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "") { precondition(a == b, "\\(a) != \\(b)") }
private func XCTAssertEqual(_ a: Double, _ b: Double, accuracy: Double) { precondition(abs(a-b) <= accuracy) }
private func XCTAssertNotEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a != b) }
private func XCTAssertGreaterThan<T: Comparable>(_ a: T, _ b: T) { precondition(a > b) }
private func XCTAssertGreaterThanOrEqual<T: Comparable>(_ a: T, _ b: T) { precondition(a >= b) }
private func XCTAssertLessThan<T: Comparable>(_ a: T, _ b: T, _ message: String = "") { precondition(a < b) }
private func XCTAssertLessThanOrEqual<T: Comparable>(_ a: T, _ b: T) { precondition(a <= b) }
''' + '\n'.join(bodies) + '\n@main struct Checks {\n    static func main() {\n' + '\n'.join(calls) + '\n    }\n}\n')
PY
# The entry point is excluded; this exercises the same test methods without XCTest.
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(find Sources/PixelDuet -name '*.swift' ! -name main.swift | sort)
swiftc -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${sources[@]}" "$tmp/Assertions.swift" -o "$tmp/assertions"
"$tmp/assertions"
