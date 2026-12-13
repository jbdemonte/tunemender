import Foundation
import ImageIO

/// A visualisation: one text file, a header of comments then a drawing program run by the graphics card.
/// The supplied scenes and those a user adds are made the same way, and live in the same folder.
public struct SceneFile: Equatable, Sendable, Identifiable {
    /// The version of the format this app reads: the number after "tmviz" on the first line.
    public static let version = 1
    public static let fileExtension = "tmviz"

    /// The file name without its extension: two files of the same name are the same scene.
    public let id: String
    public let name: String
    public let author: String
    public let summary: String
    /// What its author says of its edition: a version, a day, a page to read more, the terms it is shared under.
    /// All as written in the header, and all may be empty.
    public var version = ""
    public var date = ""
    public var homepage = ""
    public var license = ""
    /// The pictures the file carries after its code, in their order: the program reads them by number.
    public var images: [Picture] = []
    /// The text without what is attached to it: what the graphics card compiles.
    public var code = ""

    /// A picture carried by a scene: the bytes of an image file, as its author made it.
    public struct Picture: Equatable, Sendable {
        public let name: String
        public let data: Data
        public let width: Int
        public let height: Int
    }

    /// What a scene may carry, and how much of it.
    public static let mostImages = 4
    public static let widestImage = 4096
    public static let heaviestImage = 4 << 20
    public static let heaviestFile = 12 << 20
    /// All the pictures of a scene together cover at most this many points: what one of the widest covers.
    /// It bounds the memory a scene takes on the graphics card, whatever the files weigh.
    public static let mostPoints = widestImage * widestImage
    /// Whether the scene reads the picture it drew the frame before.
    public let feedback: Bool
    public let source: String
    public let url: URL
    /// True for a supplied file the user never touched: its name is in the ledger and its content
    /// still holds the recorded hash. Everything else in the folder was added or changed by the user.
    public let supplied: Bool

    public struct Failure: Error, Equatable, Sendable {
        public let url: URL
        public let message: String
        public init(url: URL, message: String) { self.url = url; self.message = message }
    }

    /// Every word must occur somewhere in the scene's metadata, ignoring accents and case.
    public static func matching(_ search: String, in scenes: [SceneFile]) -> [SceneFile] {
        func plain(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let words = plain(search).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return scenes }
        return scenes.filter { item in
            let text = plain([item.name, item.author, item.summary, item.id, item.version, item.date, item.license].joined(separator: " "))
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Reads the header. The program itself is checked later, when the graphics card compiles it.
    public static func parse(_ text: String, url: URL, supplied: Bool) throws -> SceneFile {
        let lines = text.components(separatedBy: .newlines)
        var fields: [String: String] = [:]
        var announced: String?
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard line.hasPrefix("//") else { break }
            let comment = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if index == 0 || announced == nil, comment.lowercased().hasPrefix("tmviz") {
                announced = comment.dropFirst(5).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let colon = comment.firstIndex(of: ":") else { continue }
            let key = comment[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = comment[comment.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !key.contains(" "), fields[key] == nil { fields[key] = value }
        }
        guard let announced else {
            throw Failure(url: url, message: L("The first line must be “// tmviz %@”.", "\(version)"))
        }
        guard let number = Int(announced), number >= 1, number <= version else {
            throw Failure(url: url, message: L("Format “tmviz %1$@” is not known to this version of TuneMender, which reads “tmviz %2$@”.", announced, "\(version)"))
        }
        guard let name = fields["name"], !name.isEmpty else {
            throw Failure(url: url, message: L("The line “// name: …” is missing from the header."))
        }
        guard text.range(of: #"\bscene\s*\("#, options: .regularExpression) != nil else {
            throw Failure(url: url, message: L("The function “float4 scene(Scene s, float2 uv)” is missing."))
        }
        let parts = try detach(text, url: url)
        var scene = SceneFile(id: url.deletingPathExtension().lastPathComponent, name: name, author: fields["author"] ?? "",
                              summary: fields["about"] ?? "", feedback: ["true", "yes", "1"].contains((fields["feedback"] ?? "").lowercased()),
                              source: text, url: url, supplied: supplied)
        scene.version = fields["version"] ?? ""
        scene.date = fields["date"] ?? ""
        scene.homepage = fields["url"] ?? fields["homepage"] ?? fields["website"] ?? ""
        scene.license = fields["license"] ?? fields["licence"] ?? ""
        scene.code = parts.code
        scene.images = parts.images
        return scene
    }

    /// Reads every scene of one folder, in the order of their names. A file is `supplied` when its
    /// name is in the ledger and its content still holds the recorded hash. When the folder holds
    /// no readable `bars`, the bundled one is read too, so that there is always a scene to draw.
    public static func load(in folder: URL, ledger: URL? = nil,
                            fallback: URL? = nil) -> (scenes: [SceneFile], failures: [Failure]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let recorded = ledger.map { SuppliedFiles.recorded(in: $0) } ?? [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var scenes: [SceneFile] = []
        var failures: [Failure] = []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where url.pathExtension.lowercased() == fileExtension && !url.lastPathComponent.hasPrefix(".") {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > heaviestFile {
                failures.append(Failure(url: url, message: L("The file is too large (at most 12 MB).")))
                continue
            }
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
                failures.append(Failure(url: url, message: L("The file cannot be read as text.")))
                continue
            }
            let supplied = recorded[url.lastPathComponent] == SuppliedFiles.hash(of: data)
            do { scenes.append(try parse(text, url: url, supplied: supplied)) }
            catch let failure as Failure { failures.append(failure) }
            catch { failures.append(Failure(url: url, message: error.localizedDescription)) }
        }
        // The safety net stays in the bundle: a folder without a readable bars still draws one.
        if !scenes.contains(where: { $0.id == "bars" }), let fallback,
           FileManager.default.fileExists(atPath: fallback.path) {
            if let data = try? Data(contentsOf: fallback), let text = String(data: data, encoding: .utf8) {
                let supplied = recorded[fallback.lastPathComponent] == SuppliedFiles.hash(of: data)
                do { scenes.append(try parse(text, url: fallback, supplied: supplied)) }
                catch let failure as Failure { failures.append(failure) }
                catch { failures.append(Failure(url: fallback, message: error.localizedDescription)) }
            } else {
                failures.append(Failure(url: fallback, message: L("The file cannot be read as text.")))
            }
        }
        scenes.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (scenes, failures)
    }

    // MARK: What a scene carries

    /// What opens a block attached to a scene. After the code, a file may end with blocks
    /// "/* tmviz <kind> <name>", a body in Base64, then "*/". Pictures are of kind "image";
    /// a kind this version does not know is passed over, so that a file made for a later one still plays.
    public static let blockOpening = "/* tmviz "

    /// The code of a scene and the pictures that follow it.
    static func detach(_ text: String, url: URL) throws -> (code: String, images: [Picture]) {
        guard let first = text.range(of: blockOpening) else { return (text, []) }
        let malformed = Failure(url: url, message: L("A block at the end of the file is malformed."))
        var images: [Picture] = []
        var rest = text[first.lowerBound...]
        while true {
            rest = rest.drop { $0.isWhitespace }
            if rest.isEmpty { break }
            // Blocks follow one another to the end: nothing else comes after the first.
            guard rest.hasPrefix(blockOpening), let close = rest.range(of: "*/"), let line = rest[..<close.lowerBound].firstIndex(where: \.isNewline) else { throw malformed }
            let words = rest[rest.index(rest.startIndex, offsetBy: blockOpening.count)..<line].split(separator: " ")
            guard words.count == 2 else { throw malformed }
            let name = String(words[1])
            guard (1...32).contains(name.count), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { throw malformed }
            if words[0] == "image" {
                guard images.count < mostImages else { throw Failure(url: url, message: L("A visualization holds at most 4 images.")) }
                guard !images.contains(where: { $0.name == name }) else { throw Failure(url: url, message: L("Two images are named “%@”.", name)) }
                let unreadable = Failure(url: url, message: L("The image “%@” cannot be read.", name))
                let tooLarge = Failure(url: url, message: L("The image “%@” is too large (at most 4096 points a side and 4 MB).", name))
                let body = rest[rest.index(after: line)..<close.lowerBound]
                // The size is known from the length of the text: what is too heavy is not even decoded.
                guard body.utf8.count / 4 * 3 <= heaviestImage + (1 << 16) else { throw tooLarge }
                guard let data = Data(base64Encoded: String(body), options: .ignoreUnknownCharacters), !data.isEmpty else { throw unreadable }
                guard data.count <= heaviestImage else { throw tooLarge }
                // Its width and height are read from its first bytes, before anything is drawn from it.
                guard let size = pixels(of: data) else { throw unreadable }
                guard size.width <= widestImage, size.height <= widestImage else { throw tooLarge }
                guard !turned(data) else { throw Failure(url: url, message: L("The image “%@” is turned by a tag in its file: save it again upright.", name)) }
                images.append(Picture(name: name, data: data, width: size.width, height: size.height))
                guard images.reduce(0, { $0 + $1.width * $1.height }) <= mostPoints else {
                    throw Failure(url: url, message: L("The images of a visualization are too large together (at most 16,777,216 pixels in all)."))
                }
            }
            rest = rest[close.upperBound...]
        }
        return (String(text[..<first.lowerBound]), images)
    }

    /// The width and height an image file announces, or nil when it is not one this Mac reads.
    public static func pixels(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// Whether an image file says it is to be shown turned or mirrored, as cameras write it. The graphics card
    /// reads no such file: a scene carries its pictures upright.
    public static func turned(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let way = facts[kCGImagePropertyOrientation] as? Int else { return false }
        return way != 1
    }

    /// The text of a scene with one more picture after it, or with the one of that name replaced.
    public static func attaching(_ data: Data, named name: String, to text: String) -> String {
        let bare = removing(image: name, from: text)
        let encoded = data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        return bare.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + blockOpening + "image " + name + "\n" + encoded + "\n*/\n"
    }

    /// The text of a scene without the picture of that name.
    public static func removing(image name: String, from text: String) -> String {
        let opening = blockOpening + "image " + name + "\n"
        guard let start = text.range(of: opening), let close = text.range(of: "*/", range: start.upperBound..<text.endIndex) else { return text }
        let before = text[..<start.lowerBound], after = text[close.upperBound...].drop { $0.isWhitespace }
        return before.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + (after.isEmpty ? "" : "\n" + after)
    }

    /// Who made it, which version and when, on one line: only what the header gives.
    public var credit: String {
        let edition = version.isEmpty ? "" : (version.first?.isNumber == true ? "v" + version : version)
        return [author, edition, date].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The page of the scene, when the header gives an address of the web: nothing else is ever opened.
    public var link: URL? {
        guard let address = URL(string: homepage), let scheme = address.scheme?.lowercased(), ["https", "http"].contains(scheme), address.host?.isEmpty == false else { return nil }
        return address
    }

    // MARK: The program handed to the graphics card

    /// Everything a scene may read, as the documentation must list it: fields of `s`, then functions.
    public static let contract: [String] = [
        "s.time", "s.resolution", "s.aspect", "s.position", "s.duration", "s.playing",
        "s.level", "s.bass", "s.mid", "s.treble", "s.beat", "s.flow",
        "s.delta", "s.left", "s.right", "s.peakLeft", "s.peakRight",
        "spectrum", "peak", "wave", "curve", "history", "cover", "image", "imageAspect", "title", "artist", "nameplate", "previous", "centered", "hue", "glow",
    ]

    /// The number of lines put before the scene's own text.
    public static var preludeLines: Int { prelude.components(separatedBy: "\n").count - 1 }

    /// The scene wrapped in what feeds it and what calls it. Errors are reported with the scene's own line numbers.
    public var metalSource: String {
        // Each picture has a constant of its name, so that the code does not depend on their order: IMG_plate.
        let named = images.enumerated().map { "constant int IMG_\($0.element.name) = \($0.offset);\n" }.joined()
        return SceneFile.prelude + named + "#line 1\n" + code + "\n" + SceneFile.epilogue
    }

    public static let prelude = """
    #include <metal_stdlib>
    using namespace metal;

    // A soft edge from a to b, whichever of the two is the larger: the language leaves the
    // result open when a is above b, and scenes are written both ways. Every card now agrees.
    static float tm_smoothstep(float a, float b, float x) {
        float d = b - a;
        float t = d == 0.0 ? step(a, x) : clamp((x - a) / d, 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    }
    static float2 tm_smoothstep(float a, float b, float2 x) { return float2(tm_smoothstep(a, b, x.x), tm_smoothstep(a, b, x.y)); }
    static float3 tm_smoothstep(float a, float b, float3 x) { return float3(tm_smoothstep(a, b, x.x), tm_smoothstep(a, b, x.y), tm_smoothstep(a, b, x.z)); }
    static float4 tm_smoothstep(float a, float b, float4 x) { return float4(tm_smoothstep(a, b, x.x), tm_smoothstep(a, b, x.y), tm_smoothstep(a, b, x.z), tm_smoothstep(a, b, x.w)); }
    static float2 tm_smoothstep(float2 a, float2 b, float2 x) { return float2(tm_smoothstep(a.x, b.x, x.x), tm_smoothstep(a.y, b.y, x.y)); }
    static float3 tm_smoothstep(float3 a, float3 b, float3 x) { return float3(tm_smoothstep(a.x, b.x, x.x), tm_smoothstep(a.y, b.y, x.y), tm_smoothstep(a.z, b.z, x.z)); }
    static float4 tm_smoothstep(float4 a, float4 b, float4 x) { return float4(tm_smoothstep(a.x, b.x, x.x), tm_smoothstep(a.y, b.y, x.y), tm_smoothstep(a.z, b.z, x.z), tm_smoothstep(a.w, b.w, x.w)); }
    #define smoothstep tm_smoothstep

    struct Scene {
        float time;
        float2 resolution;
        float aspect;
        float position;
        float duration;
        float playing;
        float level;
        float bass;
        float mid;
        float treble;
        float beat;
        float flow;
        float delta;
        float left;
        float right;
        float peakLeft;
        float peakRight;
        texture2d<float> tm_spectrum;
        texture2d<float> tm_wave;
        texture2d<float> tm_history;
        texture2d<float> tm_cover;
        texture2d<float> tm_previous;
        texture2d<float> tm_words;
        texture2d<float> tm_image0;
        texture2d<float> tm_image1;
        texture2d<float> tm_image2;
        texture2d<float> tm_image3;
        sampler tm_sampler;
        float tm_head;
        float tm_cover_there;
    };

    static float4 tm_row(texture2d<float> t, float x, uint row) {
        float last = float(t.get_width() - 1);
        float p = clamp(x, 0.0, 1.0) * last;
        uint a = uint(floor(p));
        uint b = min(a + 1, uint(last));
        return mix(t.read(uint2(a, row)), t.read(uint2(b, row)), p - float(a));
    }

    // The same through a rounded curve rather than straight segments: no corner at each value.
    static float tm_round(texture2d<float> t, float x, uint row) {
        int last = int(t.get_width()) - 1;
        float p = clamp(x, 0.0, 1.0) * float(last);
        int i = int(floor(p));
        float f = p - float(i);
        float a = t.read(uint2(uint(max(i - 1, 0)), row)).r;
        float b = t.read(uint2(uint(i), row)).r;
        float c = t.read(uint2(uint(min(i + 1, last)), row)).r;
        float d = t.read(uint2(uint(min(i + 2, last)), row)).r;
        float v = b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a)));
        return clamp(v, 0.0, 1.0);
    }

    // The level of the frequencies at x: 0 is the low end, 1 the high end.
    static float spectrum(Scene s, float x) { return tm_round(s.tm_spectrum, x, 0); }

    // The same with peaks that hold a moment and fall.
    static float peak(Scene s, float x) { return tm_round(s.tm_spectrum, x, 1); }

    // The signal being played, left and right, each from -1 to 1; x runs over about 23 ms.
    static float2 wave(Scene s, float x) { return tm_row(s.tm_wave, x, 0).rg; }

    // The signal with its roughness smoothed away: a supple line where wave() is a jagged one.
    static float2 curve(Scene s, float x) {
        float2 sum = float2(0.0);
        float total = 0.0;
        for (int k = -5; k <= 5; k++) {
            float weight = exp(-float(k * k) / 9.0);
            sum += tm_row(s.tm_wave, x + float(k) * 0.004, 0).rg * weight;
            total += weight;
        }
        return sum / total;
    }

    // How bright a point is at a distance from a line of that width: a full core, then a halo
    // that fades. Lines drawn with it look lit instead of cut out.
    static float glow(float distance, float width) {
        float core = smoothstep(width, width * 0.3, distance);
        float halo = width * width / (distance * distance + width * width);
        return core + 0.45 * halo * (1.0 - core);
    }

    // The spectrum of a moment ago: age 0 is now, age 1 is about four seconds back.
    static float history(Scene s, float x, float age) {
        float rows = float(s.tm_history.get_height());
        float p = clamp(age, 0.0, 1.0) * (rows - 1.0);
        float a = floor(p);
        float ra = fmod(s.tm_head - a + rows, rows);
        float rb = fmod(s.tm_head - min(a + 1.0, rows - 1.0) + rows, rows);
        float blend = p - a;
        blend = blend * blend * (3.0 - 2.0 * blend);
        return mix(tm_round(s.tm_history, x, uint(ra)), tm_round(s.tm_history, x, uint(rb)), blend);
    }

    // The cover of the track; transparent black when there is none.
    static float4 cover(Scene s, float2 uv) {
        if (s.tm_cover_there < 0.5 || uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return float4(0.0); }
        return s.tm_cover.sample(s.tm_sampler, float2(uv.x, 1.0 - uv.y));
    }

    // A picture the scene carries: its colour at uv, from 0 to 1 across it, and how opaque it is there.
    // n is its number, 0 for the first of the file. Nothing outside it, nor when there is no such picture.
    constexpr sampler tm_smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    static float4 image(Scene s, int n, float2 uv) {
        // Read first, masked after: reading inside the test would leave the card unsure of how
        // fine a copy of the picture to use along its edge, and draw a line there.
        float2 at = float2(uv.x, 1.0 - uv.y);
        float4 read = float4(0.0);
        if (n == 0) { read = s.tm_image0.sample(tm_smooth, at); }
        else if (n == 1) { read = s.tm_image1.sample(tm_smooth, at); }
        else if (n == 2) { read = s.tm_image2.sample(tm_smooth, at); }
        else if (n == 3) { read = s.tm_image3.sample(tm_smooth, at); }
        float inside = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
        // Kept multiplied by its opacity on the card (see Picture.bytes); given back apart from it.
        return float4(read.a > 0.0 ? read.rgb / read.a : float3(0.0), read.a) * inside;
    }

    // Its width divided by its height; 1 when there is no such picture.
    static float imageAspect(Scene s, int n) {
        if (n == 0) { return float(s.tm_image0.get_width()) / float(s.tm_image0.get_height()); }
        if (n == 1) { return float(s.tm_image1.get_width()) / float(s.tm_image1.get_height()); }
        if (n == 2) { return float(s.tm_image2.get_width()) / float(s.tm_image2.get_height()); }
        if (n == 3) { return float(s.tm_image3.get_width()) / float(s.tm_image3.get_height()); }
        return 1.0;
    }

    // The name of the track, written by hand: how much ink there is at uv, from 0 to 1.
    // uv goes from 0 to 1 across a strip eight times as wide as it is tall; the writing is in the middle of it.
    static float title(Scene s, float2 uv) {
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return 0.0; }
        return s.tm_words.sample(s.tm_sampler, float2(uv.x, (1.0 - uv.y) / 3.0)).r;
    }

    // The name of who plays it, written the same way on a strip of the same shape.
    static float artist(Scene s, float2 uv) {
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return 0.0; }
        return s.tm_words.sample(s.tm_sampler, float2(uv.x, (2.0 - uv.y) / 3.0)).r;
    }

    // The name of the track once more, in printed capitals, heavy and slanted, as on the front of a machine;
    // on a strip of the same shape.
    static float nameplate(Scene s, float2 uv) {
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { return 0.0; }
        return s.tm_words.sample(s.tm_sampler, float2(uv.x, (3.0 - uv.y) / 3.0)).r;
    }

    // What this scene drew the frame before (needs "// feedback: true").
    static float4 previous(Scene s, float2 uv) {
        return s.tm_previous.sample(s.tm_sampler, float2(uv.x, 1.0 - uv.y));
    }

    // uv with the origin in the middle and square units: y from -1 to 1, x from -aspect to aspect.
    static float2 centered(Scene s, float2 uv) { return (uv - 0.5) * float2(2.0 * s.aspect, 2.0); }

    // A colour of the rainbow: 0 and 1 are red.
    static float3 hue(float h) {
        float3 k = fract(float3(h) + float3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0;
        return clamp(abs(k) - 1.0, 0.0, 1.0);
    }


    """

    public static let epilogue = """

    struct TMUniforms {
        float time;
        float position;
        float duration;
        float playing;
        float level;
        float bass;
        float mid;
        float treble;
        float beat;
        float flow;
        float head;
        float coverThere;
        float delta;
        float left;
        float right;
        float peakLeft;
        float peakRight;
        float2 resolution;
    };

    struct TMVertex {
        float4 position [[position]];
        float2 uv;
    };

    vertex TMVertex tm_vertex(uint id [[vertex_id]]) {
        float2 corner = float2(float((id << 1) & 2), float(id & 2));
        TMVertex out;
        out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
        out.uv = corner;
        return out;
    }

    fragment float4 tm_fragment(TMVertex in [[stage_in]],
                                constant TMUniforms &u [[buffer(0)]],
                                texture2d<float> spectrumTexture [[texture(0)]],
                                texture2d<float> waveTexture [[texture(1)]],
                                texture2d<float> historyTexture [[texture(2)]],
                                texture2d<float> coverTexture [[texture(3)]],
                                texture2d<float> previousTexture [[texture(4)]],
                                texture2d<float> wordsTexture [[texture(5)]],
                                texture2d<float> image0 [[texture(6)]],
                                texture2d<float> image1 [[texture(7)]],
                                texture2d<float> image2 [[texture(8)]],
                                texture2d<float> image3 [[texture(9)]],
                                sampler linear [[sampler(0)]]) {
        Scene s;
        s.time = u.time;
        s.resolution = u.resolution;
        s.aspect = u.resolution.x / max(u.resolution.y, 1.0);
        s.position = u.position;
        s.duration = u.duration;
        s.playing = u.playing;
        s.level = u.level;
        s.bass = u.bass;
        s.mid = u.mid;
        s.treble = u.treble;
        s.beat = u.beat;
        s.flow = u.flow;
        s.delta = u.delta;
        s.left = u.left;
        s.right = u.right;
        s.peakLeft = u.peakLeft;
        s.peakRight = u.peakRight;
        s.tm_spectrum = spectrumTexture;
        s.tm_wave = waveTexture;
        s.tm_history = historyTexture;
        s.tm_cover = coverTexture;
        s.tm_previous = previousTexture;
        s.tm_words = wordsTexture;
        s.tm_image0 = image0;
        s.tm_image1 = image1;
        s.tm_image2 = image2;
        s.tm_image3 = image3;
        s.tm_sampler = linear;
        s.tm_head = u.head;
        s.tm_cover_there = u.coverThere;
        return scene(s, in.uv);
    }

    """
}
