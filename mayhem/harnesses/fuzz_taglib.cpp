// Music tag reader: CTagLoaderTagLib::Load, what Kodi runs on every scanned audio file. The
// first input byte picks the file extension Load dispatches on; the rest is the file.
#include "kodi_env.h"

#include "music/tags/MusicInfoTag.h"
#include "music/tags/TagLoaderTagLib.h"

#include <cstddef>
#include <cstdint>

static const char* const kExts[] = {"mp3", "flac", "ogg", "oga", "m4a", "wma", "ape", "wv",
                                    "mpc", "aif", "wav", "opus", "dsf", "spx", "tta", "mp4"};

extern "C" int LLVMFuzzerInitialize(int*, char***)
{
  mayhem_kodi::SetUp();
  return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  if (size < 1)
    return -1;
  const std::string path = mayhem_kodi::g_temp + "/input." +
                           kExts[data[0] % (sizeof(kExts) / sizeof(kExts[0]))];
  mayhem_kodi::WriteFile(path, data + 1, size - 1);
  MUSIC_INFO::CMusicInfoTag tag;
  EmbeddedArt art;
  CTagLoaderTagLib loader;
  loader.Load(path, tag, &art);
  return 0;
}
