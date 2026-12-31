// Recipe suite: the modelling scripts in `examples/` are the LLM-facing dialect
// contract in executable form. Every recipe must
//
//   * statically check and execute through `ScriptEngine.run` within 60 s,
//   * bind `part` to a sane closed solid (finite bbox, volume > 0, bounded
//     triangle count, resting on the build plate when it calls `baseAtZ()`),
//   * survive `ScriptCadEngine.execute` and leave `model.stl`, `model.step`,
//     `model.glb` and `model.pgs` on disk, with the engine's mesh figures
//     agreeing with the exported STL.
//
// The tests print one line per recipe (time, triangles, volume, bbox) so the
// numbers land in the test log for the user-facing docs.

import XCTest
import PangrupaGeometry
import PangrupaScript
import PangrupaCore

final class RecipeSuiteTests: XCTestCase {

    // MARK: - Fixtures

    /// One example script.
    struct Recipe {
        /// File stem, e.g. `scandi-nightstand`.
        let name: String
        /// Absolute file URL.
        let url: URL
        /// File contents.
        let source: String
    }

    /// Wall-clock budget for one script, matching the interpreter default.
    static let budgetSeconds: Double = 60

    /// Upper bound for a single recipe's triangle count. Well above the
    /// heaviest recipe (the M3 bolt's thread) and far below anything that would
    /// make the exports slow.
    static let triangleCap = 250_000

    /// `examples/` next to `Package.swift`, found from this file's own path so
    /// it works whatever the working directory is.
    static let examplesDirectory: URL = {
        URL(fileURLWithPath: #filePath)          // …/Tests/PangrupaGeometryTests/RecipeSuiteTests.swift
            .deletingLastPathComponent()         // …/Tests/PangrupaGeometryTests
            .deletingLastPathComponent()         // …/Tests
            .deletingLastPathComponent()         // package root
            .appendingPathComponent("examples", isDirectory: true)
    }()

    /// Every `.pgs` file in `examples/`, sorted by name.
    static let recipes: [Recipe] = {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: examplesDirectory.path) else {
            return []
        }
        return names
            .filter { $0.hasSuffix(".pgs") }
            .sorted()
            .compactMap { name in
                let url = examplesDirectory.appendingPathComponent(name)
                guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return Recipe(name: String(name.dropLast(4)), url: url, source: source)
            }
    }()

    /// Collected timing lines for the report printed at the end of each test.
    private static var log: [String] = []

    // MARK: - Helpers

    private func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    private func padLeft(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
    }

    private func fixed(_ value: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", value)
    }

    private func round3(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let rounded = (value * 1000).rounded() / 1000
        return rounded == 0 ? 0 : rounded
    }

    func testTheGuideSampleBuildsAClosedAdapterWithGuides() throws {
        let adapter = try XCTUnwrap(Self.recipes.first { $0.name == "lens-adapter" })
        let result = try ScriptEngine.run(adapter.source, timeoutSeconds: Self.budgetSeconds)
        let mesh = result.mesh
        XCTAssertEqual(mesh.bbox.size.x, 67.5, accuracy: 0.05)
        XCTAssertEqual(mesh.bbox.size.y, 67.5, accuracy: 0.05)
        XCTAssertEqual(mesh.bbox.size.z, 29.8, accuracy: 0.05)
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertEqual(mesh.componentCount, 1, "the lens adapter should be one solid")
        // Two custom rulers plus three overall dimensions — display-only.
        XCTAssertEqual(result.guides.count, 5)
    }

    func testTallNightstandAndNameTagDimensions() throws {
        let nightstand = try XCTUnwrap(Self.recipes.first { $0.name == "scandi-nightstand" })
        let taller = nightstand.source.replacingOccurrences(of: "let height = 550", with: "let height = 620")
        let tag = try XCTUnwrap(Self.recipes.first { $0.name == "name-tag" })
        for (source, expected, tolerance) in [(taller, Vec3(350, 300, 620), 0.5), (tag.source, Vec3(70, 40, 5), 0.05)] {
            let mesh = try ScriptEngine.run(source, timeoutSeconds: Self.budgetSeconds).mesh
            XCTAssertEqual(mesh.bbox.size.x, expected.x, accuracy: tolerance)
            XCTAssertEqual(mesh.bbox.size.y, expected.y, accuracy: tolerance)
            XCTAssertEqual(mesh.bbox.size.z, expected.z, accuracy: tolerance)
            XCTAssertGreaterThan(mesh.volume, 0)
        }
    }

    // MARK: - Suite shape

    func testRecipeSuiteIsBroadAndWellFormed() {
        XCTAssertGreaterThanOrEqual(
            Self.recipes.count, 12,
            "the recipe suite should have at least 12 scripts, found \(Self.recipes.count) in \(Self.examplesDirectory.path)"
        )
        XCTAssertLessThanOrEqual(Self.recipes.count, 16, "the recipe suite should stay small and fast")

        let names = Self.recipes.map(\.name)
        XCTAssertEqual(names, names.sorted(), "recipes must be enumerated in a stable order")
        XCTAssertGreaterThanOrEqual(Set(names).count, 12, "recipe names must be unique")

        for recipe in Self.recipes {
            // Every recipe opens with a comment header saying what it is.
            XCTAssertTrue(
                recipe.source.hasPrefix("//"),
                "\(recipe.name): must start with a // comment header"
            )
            // Every recipe finishes by resting its part on the build plate.
            XCTAssertTrue(
                recipe.source.contains(".baseAtZ("),
                "\(recipe.name): must finish with `let part = ….baseAtZ()`"
            )
            // The final binding is `part`.
            let bindings = recipe.source.split(separator: "\n").filter {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("let part =")
            }
            XCTAssertEqual(bindings.count, 1, "\(recipe.name): must bind `let part = …` exactly once")
            XCTAssertLessThanOrEqual(recipe.source.count, 20_000, "\(recipe.name): source size limit")
            // The static gate is part of the dialect contract.
            XCTAssertNoThrow(try ScriptEngine.check(recipe.source), "\(recipe.name): static check")
        }
    }

    // MARK: - Interpreter leg

    func testEveryRecipeRunsThroughTheInterpreter() {
        XCTAssertFalse(Self.recipes.isEmpty, "no recipes found in \(Self.examplesDirectory.path)")

        var lines: [String] = []
        var worstName = ""
        var worstSeconds = 0.0
        var totalSeconds = 0.0

        for recipe in Self.recipes {
            let started = Date()
            let result: ScriptRunResult
            do {
                result = try ScriptEngine.run(recipe.source, timeoutSeconds: Self.budgetSeconds)
            } catch {
                XCTFail("\(recipe.name): \(error)")
                continue
            }
            let seconds = Date().timeIntervalSince(started)
            totalSeconds += seconds
            if seconds > worstSeconds {
                worstSeconds = seconds
                worstName = recipe.name
            }
            let mesh = result.mesh
            let box = mesh.bbox
            let size = box.size

            // No error, non-empty mesh.
            XCTAssertFalse(mesh.isEmpty, "\(recipe.name): empty mesh")
            // Finite, sensible bbox.
            XCTAssertTrue(box.isFinite, "\(recipe.name): bbox is not finite")
            for (axis, extent) in [("x", size.x), ("y", size.y), ("z", size.z)] {
                XCTAssertTrue(extent.isFinite, "\(recipe.name): \(axis) extent is not finite")
                XCTAssertGreaterThanOrEqual(extent, 4, "\(recipe.name): \(axis) extent \(extent) mm is too small")
                XCTAssertLessThanOrEqual(extent, 1200, "\(recipe.name): \(axis) extent \(extent) mm is suspiciously large")
            }
            // Positive volume, outward wound.
            XCTAssertGreaterThan(mesh.volume, 0, "\(recipe.name): zero volume")
            XCTAssertGreaterThan(mesh.signedVolume, 0, "\(recipe.name): inward-wound result")
            // Sane triangle count and a single body.
            XCTAssertLessThanOrEqual(mesh.triangles.count, Self.triangleCap, "\(recipe.name): too many triangles")
            XCTAssertEqual(mesh.componentCount, 1, "\(recipe.name): the part must be one body")
            XCTAssertTrue(mesh.isWatertight, "\(recipe.name): mesh is not watertight")
            // The build-plate contract: `baseAtZ()` leaves the part resting on z = 0.
            XCTAssertEqual(box.min.z, 0, accuracy: 1e-6, "\(recipe.name): baseAtZ must leave min z at 0")
            XCTAssertEqual(box.center.x, 0, accuracy: 1e-6, "\(recipe.name): baseAtZ must centre X")
            XCTAssertEqual(box.center.y, 0, accuracy: 1e-6, "\(recipe.name): baseAtZ must centre Y")
            // Wall-clock budget.
            XCTAssertLessThan(seconds, Self.budgetSeconds, "\(recipe.name): exceeded the 60 s budget")

            lines.append(
                pad(recipe.name, 20)
                    + padLeft(fixed(seconds, 2), 7) + " s"
                    + padLeft(String(mesh.triangles.count), 8) + " tris"
                    + padLeft(fixed(mesh.volume, 1), 12) + " mm3"
                    + "  bbox " + fixed(size.x, 1) + " x " + fixed(size.y, 1) + " x " + fixed(size.z, 1)
                    + "  steps " + String(result.steps)
            )
        }

        print("── recipe suite (interpreter) ─────────────────────────────────────────────")
        for line in lines { print(line) }
        print("   \(Self.recipes.count) recipes, total \(fixed(totalSeconds, 2)) s, worst \(worstName) \(fixed(worstSeconds, 2)) s")
        XCTAssertLessThan(totalSeconds, 60, "the recipe suite should stay well inside a minute in a debug build")
    }

    // MARK: - Engine / export leg

    func testEveryRecipeBuildsAndExportsThroughTheCadEngine() throws {
        XCTAssertFalse(Self.recipes.isEmpty, "no recipes found in \(Self.examplesDirectory.path)")

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-recipes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let engine = ScriptCadEngine(modelsDir: root, timeoutSeconds: Self.budgetSeconds)
        var lines: [String] = []
        var worstSeconds = 0.0
        var worstName = ""
        var totalSeconds = 0.0

        for recipe in Self.recipes {
            let started = Date()
            let run = engine.execute(code: recipe.source, ownerID: "recipes")
            let seconds = Date().timeIntervalSince(started)
            totalSeconds += seconds
            if seconds > worstSeconds {
                worstSeconds = seconds
                worstName = recipe.name
            }

            XCTAssertTrue(run.ok, "\(recipe.name): engine failed (\(run.stage.rawValue)): \(run.error ?? "no message")")
            guard run.ok, let artifacts = run.artifacts, let figures = run.mesh else { continue }

            // All four artifacts exist and are non-empty.
            let manager = FileManager.default
            for (label, url) in [("stl", artifacts.stl), ("step", artifacts.step)] {
                XCTAssertTrue(manager.fileExists(atPath: url.path), "\(recipe.name): model.\(label) missing")
            }
            let scriptURL = try XCTUnwrap(artifacts.script, "\(recipe.name): model.pgs missing")
            XCTAssertTrue(manager.fileExists(atPath: scriptURL.path), "\(recipe.name): model.pgs missing on disk")
            let glbURL = try XCTUnwrap(artifacts.glb, "\(recipe.name): model.glb was not written")
            XCTAssertTrue(manager.fileExists(atPath: glbURL.path), "\(recipe.name): model.glb missing on disk")

            // model.pgs holds the script that was run.
            let written = try String(contentsOf: scriptURL, encoding: .utf8)
            XCTAssertEqual(written, recipe.source, "\(recipe.name): model.pgs must hold the source verbatim")

            // STEP header and GLB magic.
            let stepData = try Data(contentsOf: artifacts.step)
            let stepText = String(decoding: stepData.prefix(64), as: UTF8.self)
            XCTAssertTrue(stepText.hasPrefix("ISO-10303-21;"), "\(recipe.name): model.step is not ISO-10303-21")
            XCTAssertTrue(stepText.contains("HEADER;"), "\(recipe.name): model.step has no HEADER")
            let glbData = try Data(contentsOf: glbURL)
            XCTAssertGreaterThan(glbData.count, 20, "\(recipe.name): model.glb is empty")
            XCTAssertEqual(String(decoding: glbData.prefix(4), as: UTF8.self), "glTF", "\(recipe.name): model.glb magic")

            // The exported STL must agree with the engine's mesh figures.
            let stlData = try Data(contentsOf: artifacts.stl)
            let stlMesh = try STLImport.load(stlData)
            XCTAssertEqual(
                stlMesh.triangles.count, figures.triangles,
                "\(recipe.name): STL triangle count vs mesh figures"
            )
            let stlSize = stlMesh.bbox.size
            for (index, extent) in [stlSize.x, stlSize.y, stlSize.z].enumerated() {
                XCTAssertEqual(
                    round3(extent), figures.bboxMM[index], accuracy: 0.002,
                    "\(recipe.name): STL bbox axis \(index) vs mesh figures \(figures.bboxMM[index])"
                )
            }
            // The STL stores f32, so the volume agrees to rounding, not bit-for-bit.
            let volumeTolerance = max(0.01, figures.volumeMM3 * 1e-5)
            XCTAssertEqual(
                round3(stlMesh.volume), figures.volumeMM3, accuracy: volumeTolerance,
                "\(recipe.name): STL volume vs mesh figures"
            )
            XCTAssertGreaterThan(figures.volumeMM3, 0, "\(recipe.name): zero volume in the figures")

            lines.append(
                pad(recipe.name, 20)
                    + padLeft(fixed(seconds, 2), 7) + " s"
                    + padLeft(String(figures.triangles), 8) + " tris"
                    + padLeft(fixed(figures.volumeMM3, 1), 12) + " mm3"
                    + "  stl " + padLeft(String(stlData.count), 9) + " B"
                    + "  step " + padLeft(String(stepData.count), 9) + " B"
                    + "  glb " + padLeft(String(glbData.count), 8) + " B"
            )
        }

        print("── recipe suite (engine + exports) ────────────────────────────────────────")
        for line in lines { print(line) }
        print("   \(Self.recipes.count) recipes, total \(fixed(totalSeconds, 2)) s, worst \(worstName) \(fixed(worstSeconds, 2)) s")
        XCTAssertLessThan(totalSeconds, 90, "the engine leg should stay inside a minute and a half in a debug build")
    }
}
