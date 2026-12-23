// The ambient science backdrops.
import AppKit
import SwiftUI
import XCTest

@testable import MarkView

/// Living Cell, crystal growth, diffusion, interference and convection.
enum WelcomeScienceChecks: WelcomeCheckGroup {
    @MainActor
    static func run() {
        let sceneIDs = ["living-cell", "crystal-growth", "molecular-diffusion", "wave-interference", "thermal-convection"]
        let scenes = WelcomeBackdrop.animated.filter { $0.ambientDescription != nil }
        XCTAssertEqual(scenes.map(\.rawValue), sceneIDs)
        for scene in scenes {
            for theme in [AppTheme.classicDark, .classicLight] { hostedScene(scene, theme: theme) }
        }
        let palette = AppPalette(themePalette(.classicDark))
        let builder = BackdropBuilder(size: CGSize(width: 800, height: 600), colors: BackdropColors(palette), scale: 2, animated: true, seed: 11)
        guard let cell = scenes.first else { return }
        livingCell(builder.layers(for: cell).flatMap(allLayers))
        let layersByScene = Dictionary(uniqueKeysWithValues: scenes.map { ($0.rawValue, builder.layers(for: $0).flatMap(allLayers)) })
        otherScenes(layersByScene)
    }

    @MainActor
    private static func hostedScene(_ scene: WelcomeBackdrop, theme: AppTheme) {
        let size = CGSize(width: 1080, height: 690)
        let (window, hosting) = host(WelcomeHostSetup(project: nil, git: false, theme: theme, size: size, still: true, backdrop: scene))
        defer { window.close() }
        settle(hosting)
        guard let view = descendants(hosting).compactMap({ $0 as? BackdropHostView }).first,
              let root = view.layer, let stage = root.sublayers?.first else {
            XCTFail("Missing ambient backdrop for \(scene.title)")
            return
        }
        XCTAssertEqual(stage.frame, CGRect(origin: .zero, size: size))
        XCTAssertLessThanOrEqual(stage.opacity, 0.31)
        XCTAssertLessThan(stage.speed, 1)
        XCTAssertFalse(view.isAnimating)
        let background = NSColor(AppPalette(themePalette(theme)).model.bg)
        guard let frame = presentationImage(root, size: size, background: background),
              let blank = presentationImage(CALayer(), size: size, background: background) else {
            XCTFail("Could not render \(scene.title)")
            return
        }
        coversCorners(frame, blank: blank, size: size, scene: scene)
        snapshot(hosting, "ambient-\(scene.rawValue)-\(theme.id)")
    }

    @MainActor
    private static func coversCorners(_ frame: CGImage, blank: CGImage, size: CGSize, scene: WelcomeBackdrop) {
        for point in [CGPoint(x: 4, y: 4), CGPoint(x: size.width - 55, y: 4),
                      CGPoint(x: 4, y: size.height - 55), CGPoint(x: size.width - 55, y: size.height - 55)] {
            let edge = CGRect(origin: point, size: CGSize(width: 50, height: 50))
            guard let visible = frame.cropping(to: edge), let backdrop = blank.cropping(to: edge) else { continue }
            XCTAssertGreaterThan(differingShare(visible, backdrop, threshold: 3), 0.75, "\(scene.title) extends to \(point)")
        }
    }

    @MainActor
    private static func livingCell(_ organelles: [CALayer]) {
        for name in ["plasma-membrane", "nucleus", "nucleolus", "chromatin", "bound-ribosome", "rough-ER", "smooth-ER", "Golgi-cisterna",
                     "mitochondrion", "cristae", "lysosome", "peroxisome", "endosome", "centriole", "free-ribosome"] {
            XCTAssertTrue(organelles.contains { $0.name == name }, "Living Cell draws \(name)")
        }
        XCTAssertEqual(organelles.filter { $0.name == "animal-cell" }.count, 3)
        XCTAssertNotNil(organelles.first { $0.name == "plasma-membrane" }?.animation(forKey: "path"))
        for transport in ["ER-to-Golgi", "Golgi-to-membrane", "endocytosis"] {
            XCTAssertTrue(organelles.contains { $0.name == transport && $0.animation(forKey: "transport") != nil })
        }
    }

    @MainActor
    private static func otherScenes(_ layersByScene: [String: [CALayer]]) {
        XCTAssertEqual(layersByScene["crystal-growth"]?.filter { $0.name == "salt-crystal" }.count, 4)
        XCTAssertTrue(layersByScene["crystal-growth"]?.contains { layer in
            guard layer.name == "ionic-lattice-connection",
                  let bond = layer.animation(forKey: "opacity") as? CAKeyframeAnimation else { return false }
            return bond.duration >= 80 && (bond.values as? [Int]) == [0, 0, 1, 1, 0, 0]
        } ?? false)
        XCTAssertEqual(layersByScene["molecular-diffusion"]?.filter { $0.name == "diffusing-molecule" }.count, 24)
        XCTAssertTrue(layersByScene["molecular-diffusion"]?.contains { $0.name == "association-link" && $0.animation(forKey: "opacity") != nil } ?? false)
        XCTAssertNotNil(ConvectionField.bundled)
        XCTAssertTrue(layersByScene["thermal-convection"]?.contains { $0.name == "convection-temperature" && $0.contents != nil } ?? false)
        XCTAssertTrue(layersByScene["thermal-convection"]?.contains { $0.name == "convection-filament" && $0.animation(forKey: "strokeStart") != nil } ?? false)
    }
}
