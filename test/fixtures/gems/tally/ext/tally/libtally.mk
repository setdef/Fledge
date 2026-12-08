# Builds libtally, a static library, before the extension's objects,
# with the compiler and archiver mkmf's Makefile names, and links it into
# the extension through LOCAL_LIBS, as the ffi gem's libffi.gnu.mk builds
# and links its libffi.
LIBTALLY = libtally/libtally.a
LOCAL_LIBS += $(LIBTALLY)

$(OBJS): $(LIBTALLY)

$(LIBTALLY): $(LIBTALLY_SOURCES)/tally.c $(LIBTALLY_SOURCES)/tally.h
	@mkdir -p libtally
	$(CC) $(INCFLAGS) $(CPPFLAGS) $(CFLAGS) -c $(LIBTALLY_SOURCES)/tally.c -o libtally/tally.o
	$(AR) rcs $@ libtally/tally.o
