// Fuzzes Kodi's RFC 3986 URI reference parser (xbmc/utils/URIParser.cpp), which reads URLs from
// playlists, NFO files, scrapers and JSON-RPC requests. Every component range it returns must
// lie inside the input; reading each one through Range::Get checks that.
#include "utils/URIParser.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string_view>

namespace
{
void Touch(std::string_view input, const std::optional<URIParser::Range>& range)
{
  if (range)
  {
    const std::string_view part = range->Get(input);
    volatile char c = part.empty() ? 0 : part.front() ^ part.back();
    (void)c;
  }
}
} // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  const std::string_view input(reinterpret_cast<const char*>(data), size);
  (void)URIParser::GetScheme(input);
  (void)URIParser::IsURI(input);

  const URIParser::Components scanned = URIParser::ScanReference(input);
  Touch(input, scanned.scheme);
  Touch(input, scanned.authority);
  Touch(input, scanned.path);
  Touch(input, scanned.query);
  Touch(input, scanned.fragment);

  if (const auto parsed = URIParser::ParseReference(input))
  {
    Touch(input, parsed->scheme);
    Touch(input, parsed->authority);
    Touch(input, parsed->path);
    Touch(input, parsed->query);
    Touch(input, parsed->fragment);
  }
  return 0;
}
