// Fuzzes Kodi's JSON -> CVariant parser (xbmc/utils/JSONVariantParser.cpp, Variant.cpp), the
// entry point for JSON-RPC requests (HTTP, WebSocket, TCP) and JSON from scrapers/add-ons,
// then round-trips the result through CJSONVariantWriter and re-parses it.
#include "utils/JSONVariantParser.h"
#include "utils/JSONVariantWriter.h"
#include "utils/Variant.h"

#include <cstddef>
#include <cstdint>
#include <string>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  const std::string json(reinterpret_cast<const char*>(data), size);
  CVariant value;
  if (!CJSONVariantParser::Parse(json, value))
    return 0;

  // Exercise the CVariant accessors the JSON-RPC layer uses on parsed requests.
  if (value.isObject())
  {
    (void)value["jsonrpc"].asString();
    (void)value["method"].asString();
    (void)value["id"].asInteger();
    for (auto it = value.begin_map(); it != value.end_map(); ++it)
      (void)it->second.size();
  }
  else if (value.isArray())
  {
    for (auto it = value.begin_array(); it != value.end_array(); ++it)
      (void)it->asString();
  }

  std::string out;
  if (CJSONVariantWriter::Write(value, out, true))
  {
    CVariant again;
    CJSONVariantParser::Parse(out, again);
  }
  return 0;
}
