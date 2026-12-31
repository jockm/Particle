#ifndef _PARTICLE_WCTYPE_H
#define _PARTICLE_WCTYPE_H

#include "ctype.h"

typedef int wint_t;
typedef unsigned int wctype_t;

#ifndef WEOF
#define WEOF (-1)
#endif

static inline int iswalpha(wint_t c)  { return isalpha((int)c); }
static inline int iswdigit(wint_t c)  { return isdigit((int)c); }
static inline int iswalnum(wint_t c)  { return isalnum((int)c); }
static inline int iswspace(wint_t c)  { return isspace((int)c); }
static inline int iswupper(wint_t c)  { return isupper((int)c); }
static inline int iswlower(wint_t c)  { return islower((int)c); }
static inline int iswprint(wint_t c)  { return isprint((int)c); }
static inline int iswxdigit(wint_t c) { return isxdigit((int)c); }
static inline wint_t towupper(wint_t c) { return (wint_t)toupper((int)c); }
static inline wint_t towlower(wint_t c) { return (wint_t)tolower((int)c); }

#endif
