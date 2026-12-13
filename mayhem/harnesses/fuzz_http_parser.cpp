// Fuzzes Kodi's incremental HTTP request parser (xbmc/utils/HttpParser.cpp), which the
// built-in web server / WebSocket handshake feeds raw bytes from the network.
// The first input byte chooses a chunk size so the incremental state machine is exercised
// across arbitrary packet boundaries, as a socket would deliver them.
#include "utils/HttpParser.h"

#include <cstddef>
#include <cstdint>
#include <string>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  if (size < 1)
    return 0;
  const unsigned chunk = (data[0] % 64) + 1;
  const char* bytes = reinterpret_cast<const char*>(data + 1);
  size_t len = size - 1;

  HttpParser parser;
  HttpParser::status_t status = HttpParser::Incomplete;
  for (size_t off = 0; off < len && status == HttpParser::Incomplete; off += chunk)
  {
    const size_t n = (len - off < chunk) ? len - off : chunk;
    status = parser.addBytes(bytes + off, static_cast<unsigned>(n));
  }
  if (status == HttpParser::Done)
  {
    std::string sink;
    if (const char* m = parser.getMethod())
      sink += m;
    if (const char* u = parser.getUri())
      sink += u;
    if (const char* q = parser.getQueryString())
      sink += q;
    if (const char* b = parser.getBody())
      sink.append(b, parser.getContentLength());
    for (const char* key : {"host", "content-type", "upgrade", "sec-websocket-key", "connection"})
      if (const char* v = parser.getValue(key))
        sink += v;
    volatile size_t keep = sink.size();
    (void)keep;
  }
  return 0;
}
