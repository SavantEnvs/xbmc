// Blu-ray playlist (.mpls) parser: XFILE::CMPLSParser::ReadMPLS, the entry BlurayDirectory uses.
// The input is the disc's BDMV/PLAYLIST/00000.mpls; ReadMPLS opens it through Kodi's VFS (CFile).
#include "kodi_env.h"

#include "URL.h"
#include "filesystem/bluray/MPLSParser.h"
#include "filesystem/bluray/PlaylistStructure.h"

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <map>

static std::string g_disc;

extern "C" int LLVMFuzzerInitialize(int*, char***)
{
  mayhem_kodi::SetUp();
  g_disc = mayhem_kodi::g_temp + "/disc/";
  std::filesystem::create_directories(g_disc + "BDMV/PLAYLIST");
  return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  mayhem_kodi::WriteFile(g_disc + "BDMV/PLAYLIST/00000.mpls", data, size);
  CURL url;
  url.SetHostName(g_disc);
  XFILE::BlurayPlaylistInformation playlist;
  std::map<unsigned int, XFILE::ClipInformation> clipCache;
  XFILE::CMPLSParser::ReadMPLS(url, 0, playlist, clipCache, XFILE::StreamDetails::DEFER);
  return 0;
}
