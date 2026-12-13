// Fuzzes Kodi's FTP directory-listing parser (xbmc/filesystem/FTPParse.cpp). The FTP directory
// code hands it each line of a LIST reply, i.e. text a remote FTP server controls. The input is
// split on newlines and every line is parsed, as a listing is.
#include "filesystem/FTPParse.h"

#include <cstddef>
#include <cstdint>
#include <string>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  const std::string listing(reinterpret_cast<const char*>(data), size);
  size_t start = 0;
  while (start <= listing.size())
  {
    size_t end = listing.find('\n', start);
    if (end == std::string::npos)
      end = listing.size();
    std::string line = listing.substr(start, end - start);
    if (!line.empty() && line.back() == '\r')
      line.pop_back();
    CFTPParse parse;
    if (parse.FTPParse(line))
    {
      volatile size_t keep = parse.getName().size();
      (void)keep;
      (void)parse.getFlagtrycwd();
      (void)parse.getFlagtryretr();
      (void)parse.getSize();
      (void)parse.getTime();
    }
    start = end + 1;
  }
  return 0;
}
