(ns build.bundle-listing)

(def expected-listing
  (str "ld-linux-x86-64.so.2 file executable\n"
       "libc.so.6 file plain\n"
       "libm.so.6 file plain\n"
       "witness file executable\n"
       "witness-real file plain\n"))

(def listing-script
  (str "list_entry() {\n"
       "  if [ -L \"$1\" ]; then kind=link;\n"
       "  elif [ -f \"$1\" ]; then kind=file;\n"
       "  elif [ -e \"$1\" ]; then kind=other;\n"
       "  else return 0; fi\n"
       "  if [ -x \"$1\" ]; then flag=executable; else flag=plain; fi\n"
       "  printf '%s %s %s\\n' \"$1\" \"$kind\" \"$flag\"\n"
       "}\n"
       "list_bundle() (\n"
       "  if [ -L \"$1\" ] || [ ! -d \"$1\" ]; then\n"
       "    printf '%s: expected a directory, not a symbolic link\\n' \"$1\" >&2\n"
       "    exit 1\n"
       "  fi\n"
       "  cd \"$1\"\n"
       ; In C locale, dot entries fall between these groups of visible names.
       "  for entry in *; do if [ \"$entry\" \\< . ]; then list_entry \"$entry\"; fi; done\n"
       "  for entry in .*; do case \"$entry\" in .|..) ;; *) list_entry \"$entry\" ;; esac; done\n"
       "  for entry in *; do if [ \"$entry\" \\> . ]; then list_entry \"$entry\"; fi; done\n"
       ")\n"
       "for directory do list_bundle \"$directory\"; done\n"))
