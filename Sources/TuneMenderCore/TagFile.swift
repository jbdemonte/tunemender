import Foundation
import TagBridge

/// One embedded picture as stored in an audio file.
public struct RawPicture {
    public let data: Data
    public let mime: String
    /// TagLib picture type name ("Front Cover", "Other", ...). Empty for MP4.
    public let type: String
}

/// Swift wrapper over the TagLib bridge. Not thread-safe; use from one thread.
public final class TagFile {
    public static let textKeys = ["TITLE", "ARTIST", "ALBUM", "ALBUMARTIST", "TRACKNUMBER", "DATE"]

    private var handle: OpaquePointer?
    public let url: URL

    /// Opened to write only when the path is a plain file itself: a link put in place of a track would
    /// have the tags written to the file it leads to.
    public init?(url: URL, readOnly: Bool) {
        self.url = url
        if !readOnly {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        }
        guard let handle = sd_open(url.path, readOnly ? 1 : 0) else { return nil }
        self.handle = handle
    }

    deinit { close() }

    /// Releases the file handle. Required before reopening or moving the file.
    public func close() {
        if let handle { sd_close(handle) }
        handle = nil
    }

    public var lengthMilliseconds: Int { Int(sd_length_ms(handle)) }
    public var sampleRate: Int { Int(sd_sample_rate(handle)) }
    public var bitrate: Int { Int(sd_bitrate(handle)) }
    public var flacHasID3v2: Bool { sd_flac_has_id3v2(handle) != 0 }

    public func property(_ key: String) -> String {
        guard let pointer = sd_property_get(handle, key) else { return "" }
        defer { sd_free(pointer) }
        return String(cString: pointer)
    }

    public func setProperty(_ key: String, _ value: String) {
        sd_property_set(handle, key, value)
    }

    /// Every text property, used to check that a write changed nothing else.
    public func allProperties() -> [String: String] {
        var result: [String: String] = [:]
        for index in 0..<sd_property_count(handle) {
            guard let pointer = sd_property_key(handle, index) else { continue }
            let key = String(cString: pointer)
            sd_free(pointer)
            result[key] = property(key)
        }
        return result
    }

    public func pictures() -> [RawPicture] {
        var result: [RawPicture] = []
        for index in 0..<sd_picture_count(handle) {
            var data: UnsafeMutablePointer<UInt8>?
            var size: Int32 = 0
            var mime: UnsafeMutablePointer<CChar>?
            var type: UnsafeMutablePointer<CChar>?
            guard sd_picture_get(handle, index, &data, &size, &mime, &type) != 0, let data, let mime, let type else { continue }
            result.append(RawPicture(data: Data(bytes: data, count: Int(size)),
                                     mime: String(cString: mime), type: String(cString: type)))
            sd_free(data); sd_free(mime); sd_free(type)
        }
        return result
    }

    /// Replaces all pictures with one JPEG front cover.
    public func setSinglePicture(_ jpeg: Data, width: Int, height: Int) -> Bool {
        setPictures([RawPicture(data: jpeg, mime: "image/jpeg", type: "Front Cover")])
    }

    /// Replaces all pictures with the given ones, in order.
    public func setPictures(_ pictures: [RawPicture]) -> Bool {
        let buffers = pictures.map { picture -> UnsafeMutablePointer<UInt8> in
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(picture.data.count, 1))
            picture.data.copyBytes(to: buffer, count: picture.data.count)
            return buffer
        }
        let mimes = pictures.map { strdup($0.mime) }
        let types = pictures.map { strdup($0.type) }
        defer {
            buffers.forEach { $0.deallocate() }
            mimes.forEach { free($0) }
            types.forEach { free($0) }
        }
        let infos = pictures.map { ImageInspector.inspect($0.data) }
        return sd_picture_replace_all(handle, Int32(pictures.count),
                                      buffers.map { UnsafePointer($0) }, pictures.map { Int32($0.data.count) },
                                      mimes.map { UnsafePointer($0) }, types.map { UnsafePointer($0) },
                                      infos.map { Int32($0.width) }, infos.map { Int32($0.height) }) != 0
    }

    /// Version of the ID3v2 tag of an MP3 (3 or 4); 0 when there is none or for another format.
    public var id3v2Version: Int { Int(sd_id3v2_version(handle)) }

    /// An MP3 keeps its ID3v2.3 tag; a 2.4 one is written in 2.3 when the profile asks for it.
    public func save() -> Bool { sd_save(handle, Profile.current.completesTags && Profile.current.id3v23 ? 1 : 0) != 0 }
}
