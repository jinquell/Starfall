import ApplicationServices
import Foundation

enum MenuPath {
    static func isLocal(_ path: [String]) -> Bool {
        let local: [[String]] = [
            ["Edit", "Transformations", "Make Upper Case"],
            ["Edit", "Transformations", "Make Lower Case"],
            ["Edit", "Transformations", "Capitalize"],
            ["View", "Show Path Bar"],
            ["View", "Hide Path Bar"],
            ["View", "Show Status Bar"],
            ["View", "Hide Status Bar"],
            ["Format", "Make Plain Text"],
            ["Format", "Make Rich Text"],
        ]
        return local.contains(path)
    }

    // Read through collapsed AXMenu containers. Never press a parent or guess
    // between duplicates, and never retry a press whose result is uncertain.
    static func leaf<Node>(_ path: [String], bar: Node, children: (Node) -> [Node],
                           role: (Node) -> String?, title: (Node) -> String?, enabled: (Node) -> Bool,
                           why: (String) -> Void = { _ in }) -> Node? {
        guard (2...3).contains(path.count) else { return nil }
        var parent = bar
        for (index, name) in path.enumerated() {
            let expected = index == 0 ? "AXMenuBarItem" : "AXMenuItem"
            let options = children(parent).filter { role($0) == expected && title($0) == name }
            guard options.count == 1, let item = options.first else {
                why(options.isEmpty ? "no item \"\(name)\" there" : "more than one \"\(name)\" there")
                return nil
            }
            guard enabled(item) else {
                why("\"\(name)\" cannot be chosen now")
                return nil
            }
            let menus = children(item).filter { role($0) == "AXMenu" }
            if index == path.count - 1 {
                if !menus.isEmpty { why("\"\(name)\" opens a submenu") }
                return menus.isEmpty ? item : nil
            }
            guard menus.count == 1, let menu = menus.first else {
                why("the menu \"\(name)\" was not read")
                return nil
            }
            parent = menu
        }
        return nil
    }

    static func resolve(_ path: [String], pid: pid_t, why: (String) -> Void = { _ in }) -> AXUIElement? {
        func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
            return value
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let bar = read(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else {
            why("the app's menus were not read")
            return nil
        }
        return leaf(path, bar: bar as! AXUIElement,
                    children: { read($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] },
                    role: { read($0, kAXRoleAttribute) as? String },
                    title: { read($0, kAXTitleAttribute) as? String },
                    enabled: { read($0, kAXEnabledAttribute) as? Bool == true }, why: why)
    }
}
