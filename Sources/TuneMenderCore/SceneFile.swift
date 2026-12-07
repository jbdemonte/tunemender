import Foundation

/// A visualisation: one text file, a header of comments then a drawing program run by the graphics card.
/// The scenes shipped with the app and those a user adds are made the same way.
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
    /// Whether the scene reads the picture it drew the frame before.
    public let feedback: Bool
    public let source: String
    public let url: URL
    public let builtIn: Bool

    public struct Failure: Error, Equatable, Sendable {
        public let url: URL
        public let message: String
        public init(url: URL, message: String) { self.url = url; self.message = message }
    }

    /// Reads the header. The program itself is checked later, when the graphics card compiles it.
    public static func parse(_ text: String, url: URL, builtIn: Bool) throws -> SceneFile {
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
        var scene = SceneFile(id: url.deletingPathExtension().lastPathComponent, name: name, author: fields["author"] ?? "",
                              summary: fields["about"] ?? "", feedback: ["true", "yes", "1"].contains((fields["feedback"] ?? "").lowercased()),
                              source: text, url: url, builtIn: builtIn)
        scene.version = fields["version"] ?? ""
        scene.date = fields["date"] ?? ""
        scene.homepage = fields["url"] ?? fields["homepage"] ?? fields["website"] ?? ""
        scene.license = fields["license"] ?? fields["licence"] ?? ""
        return scene
    }

    /// The scenes of `shipped` then of `added`, by name. A file added under the name of a shipped one replaces it.
    public static func load(shipped: URL?, added: URL?) -> (scenes: [SceneFile], failures: [Failure]) {
        var byID: [String: SceneFile] = [:]
        var failures: [Failure] = []
        for (folder, builtIn) in [(shipped, true), (added, false)] {
            guard let folder else { continue }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where url.pathExtension.lowercased() == fileExtension && !url.lastPathComponent.hasPrefix(".") {
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
                    failures.append(Failure(url: url, message: L("The file cannot be read as text.")))
                    continue
                }
                do { let scene = try parse(text, url: url, builtIn: builtIn); byID[scene.id] = scene }
                catch let failure as Failure {
                    failures.append(failure)
                    // A broken file does not hide the shipped scene it meant to replace.
                } catch {}
            }
        }
        let scenes = byID.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (scenes, failures)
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
        "spectrum", "peak", "wave", "curve", "history", "cover", "title", "artist", "nameplate", "previous", "centered", "hue", "glow",
    ]

    /// The number of lines put before the scene's own text.
    public static var preludeLines: Int { prelude.components(separatedBy: "\n").count - 1 }

    /// The scene wrapped in what feeds it and what calls it. Errors are reported with the scene's own line numbers.
    public var metalSource: String { SceneFile.prelude + "#line 1\n" + source + "\n" + SceneFile.epilogue }

    public static let prelude = """
    #include <metal_stdlib>
    using namespace metal;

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
        texture2d<float> tm_spectrum;
        texture2d<float> tm_wave;
        texture2d<float> tm_history;
        texture2d<float> tm_cover;
        texture2d<float> tm_previous;
        texture2d<float> tm_words;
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
        s.tm_spectrum = spectrumTexture;
        s.tm_wave = waveTexture;
        s.tm_history = historyTexture;
        s.tm_cover = coverTexture;
        s.tm_previous = previousTexture;
        s.tm_words = wordsTexture;
        s.tm_sampler = linear;
        s.tm_head = u.head;
        s.tm_cover_there = u.coverThere;
        return scene(s, in.uv);
    }

    """
}
