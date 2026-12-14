#include "TagBridge.h"

#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <string>
#include <vector>

#include <apetag.h>
#include <fileref.h>
#include <flacfile.h>
#include <id3v1tag.h>
#include <id3v2frame.h>
#include <commentsframe.h>
#include <textidentificationframe.h>
#include <id3v1genres.h>
#include <id3v2header.h>
#include <id3v2tag.h>
#include <mpegfile.h>
#include <tfilestream.h>
#include <tpropertymap.h>
#include <tvariant.h>

using namespace TagLib;

struct SDTagFile {
    std::unique_ptr<FileStream> stream;
    std::unique_ptr<FileRef> ref;
    List<VariantMap> pictures;
    int id3v2Major = 0;
};

static char *dupString(const String &s) {
    std::string utf8 = s.to8Bit(true);
    char *out = static_cast<char *>(malloc(utf8.size() + 1));
    memcpy(out, utf8.c_str(), utf8.size() + 1);
    return out;
}

SDTagFile *sd_open(const char *path, int read_only) {
    auto file = new SDTagFile();
    file->stream = std::make_unique<FileStream>(path, read_only != 0);
    if (!file->stream->isOpen()) {
        delete file;
        return nullptr;
    }
    file->ref = std::make_unique<FileRef>(file->stream.get(), true, AudioProperties::Average);
    if (file->ref->isNull() || !file->ref->file() || !file->ref->file()->isValid()) {
        delete file;
        return nullptr;
    }
    file->pictures = file->ref->complexProperties("PICTURE");
    if (auto mpeg = dynamic_cast<MPEG::File *>(file->ref->file())) {
        if (mpeg->hasID3v2Tag() && mpeg->ID3v2Tag() && mpeg->ID3v2Tag()->header()) {
            file->id3v2Major = static_cast<int>(mpeg->ID3v2Tag()->header()->majorVersion());
        }
    }
    return file;
}

void sd_close(SDTagFile *file) {
    if (!file) return;
    file->ref.reset();     // The FileRef must go before the stream it reads.
    file->stream.reset();
    delete file;
}

int sd_length_ms(const SDTagFile *file) {
    auto props = file->ref->audioProperties();
    return props ? props->lengthInMilliseconds() : 0;
}

int sd_sample_rate(const SDTagFile *file) {
    auto props = file->ref->audioProperties();
    return props ? props->sampleRate() : 0;
}

int sd_bitrate(const SDTagFile *file) {
    auto props = file->ref->audioProperties();
    return props ? props->bitrate() : 0;
}

int sd_flac_has_id3v2(const SDTagFile *file) {
    auto flac = dynamic_cast<FLAC::File *>(file->ref->file());
    return flac && flac->hasID3v2Tag() ? 1 : 0;
}

int sd_property_count(const SDTagFile *file) {
    return static_cast<int>(file->ref->properties().size());
}

char *sd_property_key(const SDTagFile *file, int index) {
    PropertyMap map = file->ref->properties();
    int i = 0;
    for (auto it = map.begin(); it != map.end(); ++it, ++i) {
        if (i == index) return dupString(it->first);
    }
    return nullptr;
}

char *sd_property_get(const SDTagFile *file, const char *key) {
    PropertyMap map = file->ref->properties();
    String k(key, String::UTF8);
    if (!map.contains(k)) return nullptr;
    return dupString(map[k].toString(" / "));
}

void sd_property_set(SDTagFile *file, const char *key, const char *value) {
    PropertyMap map = file->ref->properties();
    String k(key, String::UTF8);
    String v(value, String::UTF8);
    if (v.isEmpty()) {
        map.erase(k);
    } else {
        map.replace(k, StringList(v));
    }
    file->ref->setProperties(map);
}

int sd_picture_count(const SDTagFile *file) {
    return static_cast<int>(file->pictures.size());
}

int sd_picture_get(const SDTagFile *file, int index, uint8_t **data, int *size,
                   char **mime, char **type) {
    if (index < 0 || index >= static_cast<int>(file->pictures.size())) return 0;
    const VariantMap &picture = file->pictures[index];
    ByteVector bytes = picture.value("data").toByteVector();
    *size = static_cast<int>(bytes.size());
    *data = static_cast<uint8_t *>(malloc(bytes.size() > 0 ? bytes.size() : 1));
    memcpy(*data, bytes.data(), bytes.size());
    *mime = dupString(picture.value("mimeType").toString());
    *type = dupString(picture.value("pictureType").toString());
    return 1;
}

int sd_picture_replace_all(SDTagFile *file, int count, const uint8_t *const *data, const int *sizes,
                           const char *const *mimes, const char *const *types,
                           const int *widths, const int *heights) {
    List<VariantMap> list;
    for (int i = 0; i < count; ++i) {
        VariantMap picture;
        picture.insert("data", ByteVector(reinterpret_cast<const char *>(data[i]), static_cast<unsigned int>(sizes[i])));
        picture.insert("mimeType", String(mimes[i], String::UTF8));
        picture.insert("pictureType", String(types[i], String::UTF8));
        picture.insert("description", String());
        picture.insert("width", widths[i]);
        picture.insert("height", heights[i]);
        picture.insert("colorDepth", 24);
        picture.insert("numColors", 0);
        list.append(picture);
    }
    if (!file->ref->setComplexProperties("PICTURE", list)) return 0;
    file->pictures = list;
    return 1;
}

int sd_id3v2_version(const SDTagFile *file) {
    return file->id3v2Major;
}

int sd_save(SDTagFile *file, int force_v23) {
    if (auto mpeg = dynamic_cast<MPEG::File *>(file->ref->file())) {
        // Keep ID3v2.3 files in 2.3, or write 2.3 when asked; never add an ID3v1 tag that was not there.
        // An old file whose text is in an ID3v1 or APE tag only: an ID3v2 tag made to hold a picture would
        // hide that text from every reader. What it lacks is copied into it first.
        if (mpeg->hasID3v2Tag() || mpeg->ID3v2Tag(false)) {
            ID3v2::Tag *v2 = mpeg->ID3v2Tag(true);
            PropertyMap own = v2->properties();
            if (own.isEmpty()) {
                PropertyMap old;
                if (mpeg->hasAPETag()) old = mpeg->APETag()->properties();
                if (mpeg->hasID3v1Tag()) {
                    PropertyMap v1 = mpeg->ID3v1Tag()->properties();
                    for (auto it = v1.begin(); it != v1.end(); ++it) {
                        if (!old.contains(it->first)) old.insert(it->first, it->second);
                    }
                }
                if (!old.isEmpty()) v2->setProperties(old);
            }
        }
        ID3v2::Version version = (force_v23 || (file->id3v2Major != 0 && file->id3v2Major <= 3)) ? ID3v2::v3 : ID3v2::v4;
        if (!mpeg->save(MPEG::File::AllTags, File::StripNone, version, File::DoNotDuplicate)) return 0;
        file->id3v2Major = version == ID3v2::v3 ? 3 : 4;
        return 1;
    }
    return file->ref->save() ? 1 : 0;
}

// MARK: Separate ID3 versions

static MPEG::File *mpegOf(SDTagFile *file) {
    return file && file->ref ? dynamic_cast<MPEG::File *>(file->ref->file()) : nullptr;
}

static std::string keyOf(const char *key) {
    return key ? std::string(key) : std::string();
}

/// The text ID3v2 frame that holds `key`, when it is a text field.
static ByteVector v2FrameID(const std::string &key, int major) {
    if (key == "TITLE") return ByteVector("TIT2", 4);
    if (key == "ARTIST") return ByteVector("TPE1", 4);
    if (key == "ALBUM") return ByteVector("TALB", 4);
    if (key == "ALBUMARTIST") return ByteVector("TPE2", 4);
    if (key == "TRACKNUMBER") return ByteVector("TRCK", 4);
    if (key == "GENRE") return ByteVector("TCON", 4);
    if (key == "YEAR") return ByteVector(major >= 4 ? "TDRC" : "TYER", 4);
    return ByteVector();
}

static String joinText(const StringList &list) {
    String result;
    for (auto it = list.begin(); it != list.end(); ++it) {
        if (!result.isEmpty()) result += String(" / ");
        result += *it;
    }
    return result;
}

static String textOfFrame(const ID3v2::Frame *frame) {
    if (auto text = dynamic_cast<const ID3v2::TextIdentificationFrame *>(frame)) {
        return joinText(text->fieldList());
    }
    if (auto comment = dynamic_cast<const ID3v2::CommentsFrame *>(frame)) {
        return comment->text();
    }
    return String();
}

static bool isV1Key(const std::string &key) {
    return key == "TITLE" || key == "ARTIST" || key == "ALBUM" || key == "YEAR" ||
           key == "TRACKNUMBER" || key == "GENRE" || key == "COMMENT";
}

static String v1Field(const ID3v1::Tag *tag, const std::string &key) {
    if (!tag) return String();
    if (key == "TITLE") return tag->title();
    if (key == "ARTIST") return tag->artist();
    if (key == "ALBUM") return tag->album();
    if (key == "COMMENT") return tag->comment();
    if (key == "GENRE") return tag->genre();
    if (key == "YEAR") {
        unsigned int year = tag->year();
        return year == 0 ? String() : String(std::to_string(year).c_str(), String::UTF8);
    }
    if (key == "TRACKNUMBER") {
        unsigned int track = tag->track();
        return track == 0 ? String() : String(std::to_string(track).c_str(), String::UTF8);
    }
    return String();
}

int sd_id3v1_present(const SDTagFile *file) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    return mpeg && mpeg->hasID3v1Tag() ? 1 : 0;
}

char *sd_id3v1_field_get(const SDTagFile *file, const char *key) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    if (!mpeg || !isV1Key(keyOf(key))) return nullptr;
    String value = v1Field(mpeg->ID3v1Tag(false), keyOf(key));
    return value.isEmpty() ? nullptr : dupString(value);
}

void sd_id3v1_field_set(SDTagFile *file, const char *key, const char *value) {
    auto mpeg = mpegOf(file);
    std::string k = keyOf(key);
    if (!mpeg || !isV1Key(k)) return;
    ID3v1::Tag *tag = mpeg->ID3v1Tag(true);
    if (!tag) return;
    String v(value ? value : "", String::UTF8);
    if (k == "TITLE") tag->setTitle(v);
    else if (k == "ARTIST") tag->setArtist(v);
    else if (k == "ALBUM") tag->setAlbum(v);
    else if (k == "COMMENT") tag->setComment(v);
    else if (k == "GENRE") tag->setGenre(v);
    else if (k == "YEAR") tag->setYear(static_cast<unsigned int>(std::strtoul(value ? value : "0", nullptr, 10)));
    else if (k == "TRACKNUMBER") tag->setTrack(static_cast<unsigned int>(std::strtoul(value ? value : "0", nullptr, 10)));
}

int sd_id3v1_genre_index(const char *genre) {
    return static_cast<int>(ID3v1::genreIndex(String(genre ? genre : "", String::UTF8)));
}

static ID3v2::Tag *v2TagForEdit(MPEG::File *mpeg) {
    return mpeg->ID3v2Tag(true);
}

static int v2Major(const SDTagFile *file, const ID3v2::Tag *tag) {
    if (tag && tag->header()) return static_cast<int>(tag->header()->majorVersion());
    return file->id3v2Major;
}

int sd_id3v2_present(const SDTagFile *file) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    return mpeg && mpeg->hasID3v2Tag() ? 1 : 0;
}

char *sd_id3v2_field_get(const SDTagFile *file, const char *key) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    std::string k = keyOf(key);
    if (!mpeg) return nullptr;
    ID3v2::Tag *tag = mpeg->ID3v2Tag(false);
    if (!tag) return nullptr;
    if (k == "COMMENT") {
        ID3v2::FrameList comments = tag->frameList(ByteVector("COMM", 4));
        for (auto frame : comments) {
            if (auto comment = dynamic_cast<ID3v2::CommentsFrame *>(frame)) {
                if (!comment->description().isEmpty()) continue;
                String value = comment->text();
                return value.isEmpty() ? nullptr : dupString(value);
            }
        }
        return nullptr;
    }
    if (k == "YEAR") {
        for (const char *id : {"TYER", "TDRC"}) {
            ID3v2::FrameList frames = tag->frameList(ByteVector(id, 4));
            if (!frames.isEmpty()) {
                String value = textOfFrame(frames.front());
                if (!value.isEmpty()) return dupString(value);
            }
        }
        return nullptr;
    }
    ByteVector id = v2FrameID(k, v2Major(file, tag));
    if (id.isEmpty()) return nullptr;
    ID3v2::FrameList frames = tag->frameList(id);
    if (frames.isEmpty()) return nullptr;
    String value = textOfFrame(frames.front());
    return value.isEmpty() ? nullptr : dupString(value);
}

static void setV2Text(ID3v2::Tag *tag, const ByteVector &id, const String &value) {
    if (value.isEmpty()) {
        tag->removeFrames(id);
        return;
    }
    ID3v2::FrameList frames = tag->frameList(id);
    auto *first = frames.isEmpty() ? nullptr : dynamic_cast<ID3v2::TextIdentificationFrame *>(frames.front());
    if (!first) {
        if (!frames.isEmpty()) tag->removeFrames(id);
        auto *frame = new ID3v2::TextIdentificationFrame(id, String::UTF8);
        frame->setText(value);
        tag->addFrame(frame);
        return;
    }
    first->setText(value);
    for (unsigned int i = 1; i < frames.size(); ++i) tag->removeFrame(frames[i]);
}

static void setV2Comment(ID3v2::Tag *tag, const String &value) {
    for (auto frame : tag->frameList(ByteVector("COMM", 4))) {
        auto *comment = dynamic_cast<ID3v2::CommentsFrame *>(frame);
        if (!comment || !comment->description().isEmpty()) continue;
        if (value.isEmpty()) tag->removeFrame(comment);
        else comment->setText(value);
        return;
    }
    if (value.isEmpty()) return;
    auto *comment = new ID3v2::CommentsFrame(String::UTF8);
    comment->setLanguage("eng");
    comment->setText(value);
    tag->addFrame(comment);
}

void sd_id3v2_field_set(SDTagFile *file, const char *key, const char *value) {
    auto mpeg = mpegOf(file);
    std::string k = keyOf(key);
    if (!mpeg) return;
    if (k == "YEAR") {
        // Set the year in the frame the tag already uses, if any, else in the one its version knows.
        ID3v2::Tag *tag = v2TagForEdit(mpeg);
        if (!tag) return;
        String v(value ? value : "", String::UTF8);
        if (v.isEmpty()) {
            tag->removeFrames(ByteVector("TYER", 4));
            tag->removeFrames(ByteVector("TDRC", 4));
            return;
        }
        int major = v2Major(file, tag);
        setV2Text(tag, v2FrameID(k, major), v);
        tag->removeFrames(major >= 4 ? ByteVector("TYER", 4) : ByteVector("TDRC", 4));
        return;
    }
    ID3v2::Tag *tag = v2TagForEdit(mpeg);
    if (!tag) return;
    String v(value ? value : "", String::UTF8);
    if (k == "COMMENT") { setV2Comment(tag, v); return; }
    ByteVector id = v2FrameID(k, v2Major(file, tag));
    if (!id.isEmpty()) setV2Text(tag, id, v);
}

int sd_id3v2_frame_count(const SDTagFile *file) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    if (!mpeg) return 0;
    ID3v2::Tag *tag = mpeg->ID3v2Tag(false);
    return tag ? static_cast<int>(tag->frameList().size()) : 0;
}

char *sd_id3v2_frame_id(const SDTagFile *file, int index) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    if (!mpeg) return nullptr;
    ID3v2::Tag *tag = mpeg->ID3v2Tag(false);
    if (!tag || index < 0 || index >= static_cast<int>(tag->frameList().size())) return nullptr;
    ID3v2::FrameList frames = tag->frameList();
    ByteVector id = frames[index]->frameID();
    std::string value = id.size() > 0 ? std::string(id.data(), id.size()) : std::string();
    return dupString(String(value.c_str(), String::Latin1));
}

char *sd_id3v2_frame_text(const SDTagFile *file, int index) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    if (!mpeg) return nullptr;
    ID3v2::Tag *tag = mpeg->ID3v2Tag(false);
    if (!tag || index < 0 || index >= static_cast<int>(tag->frameList().size())) return nullptr;
    ID3v2::FrameList frames = tag->frameList();
    return dupString(textOfFrame(frames[index]));
}

unsigned char *sd_id3v2_frame_bytes(const SDTagFile *file, int index, int *size) {
    auto mpeg = mpegOf(const_cast<SDTagFile *>(file));
    auto tag = mpeg ? mpeg->ID3v2Tag(false) : nullptr;
    if (!tag || index < 0 || index >= static_cast<int>(tag->frameList().size())) return nullptr;
    auto bytes = tag->frameList()[index]->render();
    auto result = static_cast<unsigned char *>(malloc(bytes.size()));
    if (result) {
        memcpy(result, bytes.data(), bytes.size());
        *size = static_cast<int>(bytes.size());
    }
    return result;
}

int sd_save_id3v1(SDTagFile *file) {
    auto mpeg = mpegOf(file);
    if (!mpeg) return 0;
    ID3v2::Version version = file->id3v2Major == 4 ? ID3v2::v4 : ID3v2::v3;
    return mpeg->save(MPEG::File::ID3v1, File::StripNone, version, File::DoNotDuplicate) ? 1 : 0;
}

int sd_save_id3v2(SDTagFile *file, int force_v23) {
    auto mpeg = mpegOf(file);
    if (!mpeg) return 0;
    ID3v2::Tag *tag = v2TagForEdit(mpeg);
    if (!tag) return 0;
    // An existing 2.4 tag stays 2.4 unless asked otherwise; 2.3, and a new tag, are written in 2.3.
    ID3v2::Version version = (file->id3v2Major == 4 && !force_v23) ? ID3v2::v4 : ID3v2::v3;
    if (!mpeg->save(MPEG::File::ID3v2, File::StripNone, version, File::DoNotDuplicate)) return 0;
    file->id3v2Major = version == ID3v2::v3 ? 3 : 4;
    return 1;
}

void sd_free(void *pointer) {
    free(pointer);
}
