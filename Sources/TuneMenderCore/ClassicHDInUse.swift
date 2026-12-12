import Foundation

/// What the HD preparation made of the skin in use now (B3 of tasks/084): what was asked for, what
/// was composed, what is shown, whether the budget lowered the density, and what became of each
/// sheet's candidates. The settings note reads it, the report sheet shows it under "In use now", and
/// the report's JSON carries it under "in_use".
public struct ClassicHDInUse: Equatable, Sendable {
    /// The density asked for, before the budget (t).
    public let asked: Double
    /// The composed density the preparation ran at (c).
    public let wanted: Int
    /// The density actually shown (r).
    public let composed: Int
    /// Whether the budget lowered the density below what was asked.
    public let budgetLimited: Bool
    /// What became of each sheet's candidates, in the choices' order.
    public let choices: [ClassicHDChoice]

    public init(asked: Double, wanted: Int, composed: Int, budgetLimited: Bool,
                choices: [ClassicHDChoice]) {
        self.asked = asked
        self.wanted = wanted
        self.composed = composed
        self.budgetLimited = budgetLimited
        self.choices = choices
    }
}

extension ClassicSkinReport {
    /// The report as JSON, plus an "in_use" object when `inUse` is given:
    /// {"asked": t, "wanted": c, "composed": r, "budget_limited": bool,
    ///  "sheets": [{"name": <sheet file name>, "used_path": <path or null>,
    ///              "used_density": <density or null>,
    ///              "failures": [{"path", "density", "detail"}...]}...]}.
    /// The sheets follow the choices' order. A null is an NSNull, as elsewhere in this JSON, and a
    /// failure's `detail` stays English, like the resources' details.
    public func json(id: String?, inUse: ClassicHDInUse?) -> Data {
        let resources: [[String: String]] = lines.map { line -> [String: String] in
            ["name": line.resource, "status": line.status.rawValue, "detail": line.detail]
        }
        // NSNull, not a Swift nil: it is the one value JSONSerialization writes as a JSON null, and
        // the one a nil boxed in Any cannot stand for.
        let identifier: Any
        if let given = id {
            identifier = given
        } else {
            identifier = NSNull()
        }
        var report: [String: Any] = [
            "format": "classic",
            "version": ClassicSkin.readerVersion,
            "id": identifier,
            "status": status.rawValue,
            "resources": resources,
        ]
        // No "in_use" key at all when there is nothing to say: the bytes stay the ones the report
        // JSON has always been.
        if let inUse = inUse {
            report["in_use"] = Self.inUseJSON(inUse)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: report,
                                                     options: [.sortedKeys, .prettyPrinted]) else {
            // Every value here is a String, an Int, a Double, a Bool, an NSNull or an array of
            // those: nothing JSONSerialization can refuse.
            return Data()
        }
        return data
    }

    private static func inUseJSON(_ inUse: ClassicHDInUse) -> [String: Any] {
        let sheets: [[String: Any]] = inUse.choices.map { choice -> [String: Any] in
            let usedPath: Any
            let usedDensity: Any
            if let used = choice.used {
                usedPath = used.path
                usedDensity = used.density
            } else {
                usedPath = NSNull()
                usedDensity = NSNull()
            }
            let failures: [[String: Any]] = choice.failures.map { failure -> [String: Any] in
                ["path": failure.path, "density": failure.density, "detail": failure.detail]
            }
            return ["name": choice.sheet.fileName, "used_path": usedPath,
                    "used_density": usedDensity, "failures": failures]
        }
        return ["asked": inUse.asked, "wanted": inUse.wanted, "composed": inUse.composed,
                "budget_limited": inUse.budgetLimited, "sheets": sheets]
    }
}