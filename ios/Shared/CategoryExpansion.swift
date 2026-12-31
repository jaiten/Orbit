import SwiftUI

/// Which category dropdowns are open, by category id; kept between launches and shared by Today and Tasks.
enum CategoryExpansion {
    static let key = "expandedCategories"
    static func open(_ id: UUID, in defaults: UserDefaults = .standard) {
        let ids = (defaults.string(forKey: key) ?? "").split(separator: ",").map(String.init)
        if !ids.contains(id.uuidString) { defaults.set((ids + [id.uuidString]).joined(separator: ","), forKey: key) }
    }
    static func binding(_ stored: Binding<String>, id: UUID) -> Binding<Bool> {
        Binding(get: { stored.wrappedValue.split(separator: ",").contains(Substring(id.uuidString)) }, set: { open in
            var ids = stored.wrappedValue.split(separator: ",").map(String.init).filter { $0 != id.uuidString }
            if open { ids.append(id.uuidString) }
            stored.wrappedValue = ids.joined(separator: ",")
        })
    }
}
