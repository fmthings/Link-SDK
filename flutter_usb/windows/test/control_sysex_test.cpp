#include "../control_sysex.h"

#include <cassert>

int main() {
  using fmlink_usb::Bytes;
  using fmlink_usb::ControlSysEx;

  const ControlSysEx codec(0x0818101);
  const Bytes ack{0xf0, 0x7d, 0x46, 0x4c, 1, 3, 1, 2, 6, 4, 0xf7};
  assert(codec.Encode(3, {}) == ack);
  assert(codec.Reply(3, {}, ack) == Bytes{});

  const Bytes request{0x46, 0x4c, 1, 0, 1, 1, 0, 0, 1, 0, 0, 0,
                      1, 0, 0x10, 0, 0xa0, 0x70, 0x9c, 0x04, 0x67};
  const Bytes request_packet{0xf0, 0x7d, 0x46, 0x4c, 1, 1, 1, 2, 6, 4,
                             0, 0x46, 0x4c, 1, 0, 1, 1, 0,
                             0, 0, 1, 0, 0, 0, 1, 0,
                             0x14, 0x10, 0, 0x20, 0x70, 0x1c, 0x04, 0x67, 0xf7};
  assert(codec.Encode(1, request) == request_packet);

  Bytes frame(276, 0xab);
  frame[4] = 2;
  frame[5] = request[5];
  std::copy_n(request.begin() + 8, 4, frame.begin() + 8);
  frame[12] = 0;
  frame[13] = 1;
  auto reply = codec.Encode(1, frame);
  assert(reply.size() == 327);
  assert(codec.Reply(1, request, reply) == frame);
  auto wrong_id = request;
  wrong_id[8]++;
  assert(!codec.Reply(1, wrong_id, reply));
  reply[6]++;
  assert(!codec.Reply(1, request, reply));
  reply[6]--;
  reply[322] |= 0x40;  // Unused bit in the final encoding group.
  assert(!codec.Reply(1, request, reply));
  reply.pop_back();
  assert(!codec.Reply(1, request, reply));
}
