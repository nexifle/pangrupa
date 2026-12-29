// Pangrupa — shared helpers for the script engine tests.

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

/// Runs a script that is expected to succeed.
func runScript(
    _ source: String,
    timeoutSeconds: Double = 60,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> ScriptRunResult {
    do {
        return try ScriptEngine.run(source, timeoutSeconds: timeoutSeconds)
    } catch let error as ScriptError {
        XCTFail("script failed: \(error.description)\n--- source ---\n\(source)", file: file, line: line)
        throw error
    }
}

/// Runs a script that must fail and returns the error.
func scriptError(
    _ source: String,
    timeoutSeconds: Double = 60,
    file: StaticString = #filePath,
    line: UInt = #line
) -> ScriptError {
    do {
        _ = try ScriptEngine.run(source, timeoutSeconds: timeoutSeconds)
        XCTFail("expected a ScriptError but the script succeeded\n--- source ---\n\(source)", file: file, line: line)
    } catch let error as ScriptError {
        return error
    } catch {
        XCTFail("expected a ScriptError, got \(error)", file: file, line: line)
    }
    return ScriptError(message: "<no error>", line: nil, stage: .runtime)
}

/// Evaluates an expression as a top-level binding and returns its value.
func evaluateValue(
    _ expression: String,
    file: StaticString = #filePath,
    line: UInt = #line
) -> ScriptValue? {
    let source = "let value = \(expression)\nlet part = Box(1, 1, 1)"
    do {
        let result = try ScriptEngine.run(source)
        return result.variables?["value"]
    } catch {
        XCTFail("failed to evaluate `\(expression)`: \(error)", file: file, line: line)
        return nil
    }
}

/// Evaluates a numeric expression.
func evaluateNumber(
    _ expression: String,
    file: StaticString = #filePath,
    line: UInt = #line
) -> Double? {
    evaluateValue(expression, file: file, line: line)?.numberValue
}

/// Evaluates a boolean expression.
func evaluateBool(
    _ expression: String,
    file: StaticString = #filePath,
    line: UInt = #line
) -> Bool? {
    evaluateValue(expression, file: file, line: line)?.boolValue
}

func assertBounds(
    _ mesh: Mesh,
    _ expected: [Double],
    accuracy: Double = 1e-6,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let box = mesh.bbox
    let actual = [box.min.x, box.min.y, box.min.z, box.max.x, box.max.y, box.max.z]
    XCTAssertEqual(expected.count, 6, file: file, line: line)
    for (index, pair) in zip(actual, expected).enumerated() {
        XCTAssertEqual(pair.0, pair.1, accuracy: accuracy, "bounds[\(index)]", file: file, line: line)
    }
}

func assertSize(
    _ mesh: Mesh,
    _ expected: [Double],
    accuracy: Double = 1e-6,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let size = mesh.bbox.size
    let actual = [size.x, size.y, size.z]
    XCTAssertEqual(expected.count, 3, file: file, line: line)
    for (index, pair) in zip(actual, expected).enumerated() {
        XCTAssertEqual(pair.0, pair.1, accuracy: accuracy, "size[\(index)]", file: file, line: line)
    }
}

func assertRelativeVolume(
    _ mesh: Mesh,
    _ expected: Double,
    tolerance: Double,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let volume = mesh.volume
    let deviation = abs(volume - expected) / max(expected, 1e-9)
    XCTAssertLessThanOrEqual(
        deviation,
        tolerance,
        "volume \(volume) deviates from \(expected) by \(deviation * 100)%",
        file: file,
        line: line
    )
}
