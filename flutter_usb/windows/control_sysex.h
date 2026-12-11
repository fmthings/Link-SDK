#ifndef FMLINK_USB_CONTROL_SYSEX_H_
#define FMLINK_USB_CONTROL_SYSEX_H_

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace fmlink_usb {

using Bytes = std::vector<std::uint8_t>;

// USB Control v1 envelope. The Dart session validates the frame CRC.
class ControlSysEx {
 public:
  explicit ControlSysEx(std::uint32_t token)
      : header_{0xf0, 0x7d, 0x46, 0x4c, 1, 0,
                static_cast<std::uint8_t>(token & 127),
                static_cast<std::uint8_t>((token >> 7) & 127),
                static_cast<std::uint8_t>((token >> 14) & 127),
                static_cast<std::uint8_t>((token >> 21) & 127)} {}

  Bytes Encode(std::uint8_t op, const Bytes& frame) const {
    Bytes packet(header_.begin(), header_.end());
    packet.reserve(11 + frame.size() + (frame.size() + 6) / 7);
    packet[5] = op;
    for (std::size_t start = 0; start < frame.size(); start += 7) {
      const auto mask = packet.size();
      packet.push_back(0);
      for (std::size_t bit = 0; bit < std::min<std::size_t>(7, frame.size() - start); ++bit) {
        const auto value = frame[start + bit];
        packet[mask] |= static_cast<std::uint8_t>((value >> 7) << bit);
        packet.push_back(value & 127);
      }
    }
    packet.push_back(0xf7);
    return packet;
  }

  std::optional<Bytes> Reply(std::uint8_t op, const Bytes& request,
                             const Bytes& packet) const {
    if (packet.size() < 11 || packet.size() > 327 || packet.back() != 0xf7 ||
        packet[5] != op ||
        !std::equal(header_.begin(), header_.begin() + 5, packet.begin()) ||
        !std::equal(header_.begin() + 6, header_.end(), packet.begin() + 6)) {
      return std::nullopt;
    }
    if (op != 1) {
      return packet.size() == 11 ? std::optional<Bytes>(Bytes{}) : std::nullopt;
    }
    Bytes frame;
    frame.reserve(276);
    const auto end = packet.size() - 1;
    for (std::size_t pos = 10; pos < end;) {
      const auto mask = packet[pos++];
      const auto count = std::min<std::size_t>(7, end - pos);
      if (count == 0 || mask >> count || frame.size() + count > 276) {
        return std::nullopt;
      }
      for (std::size_t bit = 0; bit < count; ++bit) {
        const auto byte = packet[pos++];
        if (byte > 127) return std::nullopt;
        frame.push_back(static_cast<std::uint8_t>(byte | (((mask >> bit) & 1) << 7)));
      }
    }
    if (frame.size() < 20 || request.size() < 20 || frame[4] != 2 ||
        frame[5] != request[5] ||
        frame.size() != 20u + frame[12] + 256u * frame[13] ||
        !std::equal(request.begin() + 8, request.begin() + 12, frame.begin() + 8)) {
      return std::nullopt;
    }
    return frame;
  }

 private:
  std::array<std::uint8_t, 10> header_;
};

}  // namespace fmlink_usb

#endif
