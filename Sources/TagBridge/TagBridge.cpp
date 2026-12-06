#include "TagBridge.h"

#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

#include <apetag.h>
#include <fileref.h>
#include <flacfile.h>
#include <id3v1tag.h>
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

void sd_free(void *pointer) {
    free(pointer);
}
