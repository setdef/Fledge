/*
 * makensis names the encoding it asks iconv_open for as "CP1252//TRANSLIT",
 * whose suffix is GNU's, and musl's iconv_open refuses a name with one. This
 * takes the suffix off. The linker gives makensis' calls to it
 * (--wrap=iconv_open), so that NSIS's source stays as it was released.
 *
 * What the suffix asks for, a stand-in for a character the encoding lacks,
 * musl does for every encoding.
 */

#include <errno.h>
#include <iconv.h>
#include <string.h>

/* Longer than any encoding's name that NSIS makes (its
   CODEPAGESTR_MAXLEN). */
#define NAME_MAX_LENGTH 64

iconv_t __real_iconv_open(const char *to, const char *from);
iconv_t __wrap_iconv_open(const char *to, const char *from);

/* Copies the encoding's name in +given+ to +name+ without its suffix.
   Returns 0 when it is too long. */
static int
without_suffix(const char *given, char name[NAME_MAX_LENGTH])
{
    const char *suffix = strstr(given, "//");
    size_t length = suffix ? (size_t)(suffix - given) : strlen(given);
    if (length >= NAME_MAX_LENGTH) return 0;

    memcpy(name, given, length);
    name[length] = '\0';
    return 1;
}

iconv_t
__wrap_iconv_open(const char *to, const char *from)
{
    char to_name[NAME_MAX_LENGTH], from_name[NAME_MAX_LENGTH];
    if (without_suffix(to, to_name) && without_suffix(from, from_name)) return __real_iconv_open(to_name, from_name);

    errno = EINVAL;
    return (iconv_t)-1;
}
