#ifndef TAG_BRIDGE_H
#define TAG_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SDTagFile SDTagFile;

/// Opens an audio file. With `read_only` the file is never opened for writing.
/// Returns NULL if TagLib cannot read the file.
SDTagFile *sd_open(const char *path, int read_only);
void sd_close(SDTagFile *file);

int sd_length_ms(const SDTagFile *file);
int sd_sample_rate(const SDTagFile *file);
/// Average bitrate in kbit/s, 0 when unknown.
int sd_bitrate(const SDTagFile *file);
/// 1 if the file is a FLAC stream preceded by an ID3v2 tag.
int sd_flac_has_id3v2(const SDTagFile *file);

/// Number of property keys (TITLE, ARTIST, ...).
int sd_property_count(const SDTagFile *file);
/// Key at `index`; caller frees with sd_free.
char *sd_property_key(const SDTagFile *file, int index);
/// Values of `key` joined with " / "; NULL if absent. Caller frees with sd_free.
char *sd_property_get(const SDTagFile *file, const char *key);
/// Sets `key` to a single value; an empty value removes the key.
void sd_property_set(SDTagFile *file, const char *key, const char *value);

int sd_picture_count(const SDTagFile *file);
/// Copies picture `index`. Strings and data are malloc'd; caller frees with sd_free.
/// Returns 0 on failure.
int sd_picture_get(const SDTagFile *file, int index, uint8_t **data, int *size,
                   char **mime, char **type);
/// Replaces every embedded picture with the given ones, in order.
/// `types` are TagLib picture type names ("Front Cover", "Other", ...).
int sd_picture_replace_all(SDTagFile *file, int count, const uint8_t *const *data, const int *sizes,
                           const char *const *mimes, const char *const *types,
                           const int *widths, const int *heights);

/// Saves in place. MP3 files keep their ID3v2 major version (2.3 stays 2.3).
/// Version of the ID3v2 tag of an MP3 (3 or 4), 0 otherwise.
int sd_id3v2_version(const SDTagFile *file);
/// `force_v23` writes the ID3v2 tag of an MP3 in version 2.3 whatever it was.
int sd_save(SDTagFile *file, int force_v23);

/// 1 when the file carries an ID3v1 tag, 0 otherwise.
int sd_id3v1_present(const SDTagFile *file);
/// Value of an ID3v1 field: "TITLE", "ARTIST", "ALBUM", "YEAR", "TRACKNUMBER",
/// "GENRE" or "COMMENT". NULL when the tag or the field is absent. Caller frees with sd_free.
char *sd_id3v1_field_get(const SDTagFile *file, const char *key);
/// Sets an ID3v1 field; an empty value clears it. Creates the tag when it is absent.
void sd_id3v1_field_set(SDTagFile *file, const char *key, const char *value);
/// Index of an ID3v1 genre name, 255 when the name is not one of the fixed genres.
int sd_id3v1_genre_index(const char *genre);

/// 1 when the file carries an ID3v2 tag, 0 otherwise.
int sd_id3v2_present(const SDTagFile *file);
/// Value of an ID3v2 field, with the keys of sd_id3v1_field_get plus "ALBUMARTIST".
/// The first frame of the field is read. NULL when absent. Caller frees with sd_free.
char *sd_id3v2_field_get(const SDTagFile *file, const char *key);
/// Sets a known ID3v2 field; an empty value removes its frames. Other frames, including
/// unknown ones and pictures, are left as they are. Creates the tag when it is absent.
void sd_id3v2_field_set(SDTagFile *file, const char *key, const char *value);
/// Number of ID3v2 frames, including the ones this bridge does not interpret.
int sd_id3v2_frame_count(const SDTagFile *file);
/// Four-letter ID of frame `index`. Caller frees with sd_free; NULL when out of range.
char *sd_id3v2_frame_id(const SDTagFile *file, int index);
/// Text of frame `index`; empty for binary frames. Caller frees with sd_free.
char *sd_id3v2_frame_text(const SDTagFile *file, int index);

/// Serialized data of an unedited frame, including unknown payload. Caller frees with sd_free.
unsigned char *sd_id3v2_frame_bytes(const SDTagFile *file, int index, int *size);

/// Saves the ID3v1 tag alone, leaving ID3v2, APE tags and the audio untouched.
int sd_save_id3v1(SDTagFile *file);
/// Saves the ID3v2 tag alone, leaving ID3v1, APE tags and the audio untouched.
/// An existing 2.3 tag stays 2.3, a new one is 2.3; an existing 2.4 tag stays 2.4
/// unless `force_v23`.
int sd_save_id3v2(SDTagFile *file, int force_v23);

void sd_free(void *pointer);

#ifdef __cplusplus
}
#endif
#endif
