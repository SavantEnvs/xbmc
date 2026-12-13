// Fuzzes Kodi's elementary-stream bitstream parsers in xbmc/utils/BitStream: NAL unit framing
// (Annex B start codes and 1..4-byte length prefixes, as demuxers hand them over), SEI message
// parsing with emulation-prevention removal, HDR10+ SEI detection/removal and the ITU-T T.35
// reader. All of this runs on packet bytes straight from a media file.
//
// Byte 0 selects the codec (H.264/HEVC) and the NAL length size; the rest is the packet.
#include "utils/BitStream/HevcSei.h"
#include "utils/BitStream/ItuT35.h"
#include "utils/BitStream/NalUnits.h"
#include "utils/BitStream/SeiMessages.h"

#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

using namespace KODI::UTILS::BITSTREAM;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  if (size < 1)
    return 0;
  const uint8_t sel = data[0];
  const NalCodec codec = (sel & 1) ? NalCodec::HEVC : NalCodec::H264;
  const unsigned lengthSize = (sel >> 1) % 5; // 0 = Annex B start codes
  std::span<const uint8_t> packet(data + 1, size - 1);

  // Whole-packet SEI paths, as the HDR10+ handling in the bitstream converter uses them.
  std::vector<uint8_t> rbsp;
  const auto messages = CHevcSei::ParseSeiRbspUnclearedEmulation(packet.data(), packet.size(), rbsp);
  (void)CHevcSei::FindHdr10PlusSeiMessage(rbsp, messages);
  (void)CHevcSei::RemoveHdr10PlusFromSeiNalu(packet.data(), packet.size());

  CNalUnitReader reader(codec, packet, lengthSize);
  NalUnit unit;
  int count = 0;
  while (reader.Next(unit) && count++ < 256)
  {
    (void)IsIrap(codec, unit.type);
    (void)WithoutTrailingZeros(unit.data);
    std::vector<uint8_t> unitRbsp;
    const size_t headerSize = NalHeaderSize(codec);
    RemoveEmulationPrevention(unit.data, headerSize, unitRbsp);
    CSeiMessageReader sei(unitRbsp, headerSize);
    SeiMessage msg;
    int n = 0;
    while (sei.Next(msg) && n++ < 64)
    {
      if (msg.payloadType == 4)
      {
        const auto payload =
            std::span<const uint8_t>(unitRbsp).subspan(msg.payloadOffset, msg.payloadSize);
        const T35Message t35 = ReadT35(payload);
        if (t35.kind == T35Kind::HDR10_PLUS)
          (void)Hdr10PlusParses(t35);
      }
    }
    std::vector<uint8_t> copy(unit.data.begin(), unit.data.end());
    AddEmulationPrevention(copy, headerSize);
  }
  (void)reader.Error();
  (void)AvcCLengthSize(packet);
  (void)HvcCLengthSize(packet);
  return 0;
}
