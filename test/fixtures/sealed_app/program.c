/* The program of the app that tasks/sealed_app.rb seals on every system. It
   writes a line to the file its first argument names, so that whoever opens
   the app can tell that it ran. The file program beside this one is its
   build for arm64 macOS, committed because the systems that seal it have no
   compiler for a Mac. Build it again on a Mac with
   clang -arch arm64 -mmacosx-version-min=26.0 -Os -o program program.c */
#include <stdio.h>

int main(int argc, char **argv) {
  FILE *report = argc > 1 ? fopen(argv[1], "w") : NULL;
  if (report) {
    fputs("opened\n", report);
    fclose(report);
  }
  return 0;
}
