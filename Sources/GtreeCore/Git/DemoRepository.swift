import Foundation

extension GitService {
    public func demo() throws -> URL {
        // Reuse the sample from the previous iteration when Gtree is built in its source directory.
        let bundle = Bundle.main.bundleURL
        let legacy = bundle.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".gtree/demo", isDirectory: true)
        if fm.fileExists(atPath: legacy.appendingPathComponent(".git").path) { return try repository(legacy) }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Gtree/Canopy", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        if fm.fileExists(atPath: base.appendingPathComponent(".git").path) { return try repository(base) }
        _ = try git(base, ["init", "-b", "main"])
        _ = try git(base, ["config", "user.name", "Alex Morgan"])
        _ = try git(base, ["config", "user.email", "alex@example.test"])
        var day = 0
        func commit(_ file: String, _ text: String, _ message: String, _ author: String = "Alex Morgan") throws {
            let target = base.appendingPathComponent(file)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: target, atomically: true, encoding: .utf8)
            _ = try git(base, ["add", "--", file])
            let date = dateParser.string(from: Date().addingTimeInterval(Double(-18 + day) * 86400))
            day += 1
            _ = try git(base, ["commit", "--author", "\(author) <\(author.lowercased().replacingOccurrences(of: " ", with: "."))@example.test>", "-m", message], environment: ["GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date])
        }
        try commit("README.md", "# Canopy\n", "Initial project setup")
        try commit("src/tokens.css", ":root { --accent: #27c69a; }\n", "Introduce design tokens")
        _ = try git(base, ["tag", "v0.1.0"])
        _ = try git(base, ["switch", "-c", "feature/search"])
        try commit("src/search.js", "export const search = (items, query) => items.filter(item => item.includes(query));\n", "Add global search", "Taylor Reed")
        try commit("src/filters.js", "export const active = items => items.filter(item => item.active);\n", "Add search filters", "Taylor Reed")
        _ = try git(base, ["switch", "main"])
        try commit("src/app.js", "export const title = 'Canopy';\n", "Build application shell", "Jamie Chen")
        _ = try git(base, ["merge", "--no-ff", "feature/search", "-m", "Merge feature/search into main"])
        _ = try git(base, ["switch", "-c", "develop"])
        try commit("src/theme.js", "export const theme = 'dark';\n", "Introduce dark theme")
        try commit("src/layout.js", "export const grid = { columns: 12, gap: 16 };\n", "Refine responsive layout", "Sam Rivera")
        _ = try git(base, ["switch", "main"])
        try commit("docs/guide.md", "# Getting started\n", "Document workspace setup", "Jamie Chen")
        _ = try git(base, ["merge", "--no-ff", "develop", "-m", "Merge develop into main"])
        _ = try git(base, ["tag", "v0.2.0"])
        _ = try git(base, ["switch", "-c", "feature/dashboard"])
        try commit("src/dashboard.js", "export const widgets = ['Activity', 'Insights'];\n", "Implement insight widgets", "Taylor Reed")
        _ = try git(base, ["switch", "main"])
        try commit("README.md", "# Canopy\n\nA local-first design system.\n", "Update project documentation", "Jamie Chen")
        try "export const theme = 'dark';\nexport const radius = 8;\n".write(to: base.appendingPathComponent("src/theme.js"), atomically: true, encoding: .utf8)
        _ = try git(base, ["add", "--", "src/theme.js"])
        try "# Canopy\n\nA local-first design system.\n\n## Roadmap\n- Command palette\n".write(to: base.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "export const commands = ['Open repository', 'Switch branch'];\n".write(to: base.appendingPathComponent("src/commands.js"), atomically: true, encoding: .utf8)
        return base
    }
}
