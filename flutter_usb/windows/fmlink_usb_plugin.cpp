#include "include/fmlink_usb/fm_link_usb_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Devices.Enumeration.h>
#include <winrt/Windows.Devices.Midi.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>

#include <chrono>
#include <condition_variable>
#include <cwctype>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <random>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>

#include "control_sysex.h"

namespace fmlink_usb {
namespace {

using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;
using namespace winrt::Windows::Devices::Enumeration;
using namespace winrt::Windows::Devices::Midi;
using winrt::Windows::Foundation::AsyncStatus;
using winrt::Windows::Foundation::IClosable;
using namespace winrt::Windows::Storage::Streams;

template <typename Operation>
auto Await(Operation operation) {
  if (operation.wait_for(5s) == AsyncStatus::Started) {
    operation.Cancel();
    throw std::runtime_error("USB MIDI device lookup timed out.");
  }
  return operation.GetResults();
}

struct EndpointPair {
  winrt::hstring input;
  winrt::hstring output;
  std::string name;
  bool ambiguous = false;
};

std::wstring Upper(winrt::hstring value) {
  std::wstring text(value.c_str(), value.size());
  std::transform(text.begin(), text.end(), text.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(std::towupper(c));
  });
  return text;
}

std::map<std::string, EndpointPair> Discover() {
  const winrt::hstring container_key = L"System.Devices.ContainerId";
  const auto properties = winrt::single_threaded_vector<winrt::hstring>(
      std::vector<winrt::hstring>{container_key})
      .as<winrt::Windows::Foundation::Collections::IIterable<winrt::hstring>>();
  std::map<std::string, EndpointPair> pairs;
  const auto add = [&](const winrt::hstring& selector, bool input) {
    for (const auto& device : Await(DeviceInformation::FindAllAsync(selector, properties))) {
      const auto id = device.Id();
      const auto hardware = Upper(id);
      const auto name = device.Name();
      if (Upper(name).find(L"LINK USB") == std::wstring::npos &&
          hardware.find(L"VID_303A&PID_4008") == std::wstring::npos &&
          hardware.find(L"VID_303A&PID_4009") == std::wstring::npos) {
        continue;
      }
      const auto props = device.Properties();
      if (!props.HasKey(container_key)) continue;
      const auto container = winrt::unbox_value_or<winrt::guid>(
          props.Lookup(container_key), winrt::guid{});
      if (container == winrt::guid{}) continue;
      auto& pair = pairs[winrt::to_string(winrt::to_hstring(container))];
      auto& endpoint = input ? pair.input : pair.output;
      if (!endpoint.empty()) pair.ambiguous = true;
      endpoint = id;
      if (input) pair.name = winrt::to_string(name);
    }
  };
  add(MidiInPort::GetDeviceSelector(), true);
  add(MidiOutPort::GetDeviceSelector(), false);
  for (auto it = pairs.begin(); it != pairs.end();) {
    const auto& pair = it->second;
    if (pair.ambiguous || pair.input.empty() || pair.output.empty()) {
      it = pairs.erase(it);
    } else {
      ++it;
    }
  }
  return pairs;
}

class Inbox {
 public:
  Inbox() : wire_(1 + std::random_device{}() % 0x0fffffff) {}

  Bytes Begin(std::uint8_t op, const Bytes& request) {
    std::lock_guard lock(mutex_);
    op_ = op;
    request_ = request;
    reply_.reset();
    return wire_.Encode(op, request);
  }

  void Receive(const Bytes& packet) {
    std::lock_guard lock(mutex_);
    if (op_ == 0) return;
    if (auto reply = wire_.Reply(op_, request_, packet)) {
      reply_ = std::move(reply);
      op_ = 0;
      changed_.notify_one();
    }
  }

  std::optional<Bytes> Wait(std::chrono::milliseconds timeout) {
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, timeout, [&] { return reply_.has_value(); });
    return std::exchange(reply_, std::nullopt);
  }

  void End() {
    std::lock_guard lock(mutex_);
    op_ = 0;
  }

 private:
  const ControlSysEx wire_;
  std::mutex mutex_;
  std::condition_variable changed_;
  std::uint8_t op_ = 0;
  Bytes request_;
  std::optional<Bytes> reply_;
};

class Connection {
 public:
  ~Connection() { Close(false); }

  void Open(const EndpointPair& pair) {
    Close();
    input_ = Await(MidiInPort::FromIdAsync(pair.input));
    output_ = Await(MidiOutPort::FromIdAsync(pair.output));
    if (!input_ || !output_) throw std::runtime_error("USB MIDI port unavailable.");
    inbox_ = std::make_shared<Inbox>();
    subscription_ = input_.MessageReceived(
        winrt::auto_revoke, [weak = std::weak_ptr<Inbox>(inbox_)](
                           const MidiInPort&, const MidiMessageReceivedEventArgs& args) noexcept {
          try {
            const auto inbox = weak.lock();
            if (!inbox) return;
            const auto message = args.Message();
            if (message.Type() != MidiMessageType::SystemExclusive) return;
            const auto buffer = message.RawData();
            if (buffer.Length() > 327) return;
            Bytes bytes(buffer.Length());
            DataReader::FromBuffer(buffer).ReadBytes(bytes);
            inbox->Receive(bytes);
          } catch (...) {
            // A driver error leaves the request pending for its normal timeout.
          }
        });
    last_reply_ = Clock::now();
  }

  bool connected() const { return static_cast<bool>(inbox_); }

  Bytes Exchange(const Bytes& request) {
    if (request.size() < 20 || request.size() > 276) {
      throw std::runtime_error("Invalid Control frame.");
    }
    auto reply = Transact(1, request);
    claimed_ = true;
    last_reply_ = Clock::now();
    return reply;
  }

  void KeepAlive() {
    if (!connected() || Clock::now() - last_reply_ < 1750ms) return;
    try {
      Transact(3);
    } catch (...) {
      Close(false);
    }
  }

  void Close(bool release = true) noexcept {
    if (release && claimed_) {
      try {
        Transact(2);
      } catch (...) {
        // The transport may already be gone.
      }
    }
    claimed_ = false;
    subscription_.revoke();
    inbox_.reset();
    ClosePort(input_);
    ClosePort(output_);
  }

 private:
  template <typename Port>
  static void ClosePort(Port& port) noexcept {
    try {
      if (port) {
        if (const auto closable = port.template try_as<IClosable>()) closable.Close();
      }
    } catch (...) {
    }
    port = nullptr;
  }

  void Send(const Bytes& packet) {
    DataWriter writer;
    writer.WriteBytes(packet);
    output_.SendBuffer(writer.DetachBuffer());
  }

  Bytes Transact(std::uint8_t op, const Bytes& request = {}) {
    if (!inbox_) throw std::runtime_error("USB MIDI is disconnected.");
    const auto packet = inbox_->Begin(op, request);
    try {
      Send(packet);
      if (op == 1 && request[5] == 1) {
        if (auto reply = inbox_->Wait(500ms)) return std::move(*reply);
        // Retry only the read-only device handshake with its original ID.
        Send(packet);
        if (auto reply = inbox_->Wait(2500ms)) return std::move(*reply);
      } else if (auto reply = inbox_->Wait(op == 1 ? 3000ms : 800ms)) {
        return std::move(*reply);
      }
      throw std::runtime_error("USB MIDI request timed out.");
    } catch (...) {
      inbox_->End();
      throw;
    }
  }

  MidiInPort input_{nullptr};
  IMidiOutPort output_{nullptr};
  MidiInPort::MessageReceived_revoker subscription_;
  std::shared_ptr<Inbox> inbox_;
  Clock::time_point last_reply_{};
  bool claimed_ = false;
};

struct Call {
  std::string method;
  EncodableValue arguments;
  std::unique_ptr<Result> result;
};

void Handle(Call& call, Connection& connection) {
  if (call.method == "devices") {
    EncodableList devices;
    for (const auto& [id, pair] : Discover()) {
      devices.emplace_back(EncodableMap{
          {EncodableValue("id"), EncodableValue(id)},
          {EncodableValue("name"), EncodableValue(pair.name)}});
    }
    call.result->Success(EncodableValue(devices));
  } else if (call.method == "open") {
    connection.Close();
    const auto& args = std::get<EncodableMap>(call.arguments);
    const auto& id = std::get<std::string>(args.at(EncodableValue("path")));
    const auto pairs = Discover();
    const auto found = pairs.find(id);
    if (found == pairs.end()) throw std::runtime_error("USB MIDI device disconnected.");
    try {
      connection.Open(found->second);
    } catch (...) {
      connection.Close(false);
      throw;
    }
    call.result->Success();
  } else if (call.method == "exchange") {
    call.result->Success(EncodableValue(connection.Exchange(std::get<Bytes>(call.arguments))));
  } else if (call.method == "connected") {
    call.result->Success(EncodableValue(connection.connected()));
  } else if (call.method == "close") {
    connection.Close();
    call.result->Success();
  } else {
    call.result->NotImplemented();
  }
}

class UsbPlugin final : public flutter::Plugin {
 public:
  explicit UsbPlugin(flutter::BinaryMessenger* messenger)
      : channel_(messenger, "fm_link/usb_control",
                 &flutter::StandardMethodCodec::GetInstance()),
        worker_([this] { Run(); }) {
    channel_.SetMethodCallHandler([this](const auto& call, auto result) {
      {
        std::lock_guard lock(mutex_);
        calls_.push_back({call.method_name(),
                          call.arguments() ? *call.arguments() : EncodableValue(),
                          std::move(result)});
      }
      changed_.notify_one();
    });
  }

  ~UsbPlugin() override {
    channel_.SetMethodCallHandler(nullptr);
    {
      std::lock_guard lock(mutex_);
      stopping_ = true;
    }
    changed_.notify_one();
    worker_.join();
  }

 private:
  void Run() {
    // WinRT device operations wait on an MTA worker. The Windows Flutter
    // embedder's method-result reply can be completed on this thread.
    std::optional<std::string> initialization_error;
    try {
      winrt::init_apartment(winrt::apartment_type::multi_threaded);
    } catch (const winrt::hresult_error& error) {
      initialization_error = winrt::to_string(error.message());
    }
    {
      Connection connection;
      auto next_heartbeat = Clock::now();
      while (true) {
        std::unique_lock lock(mutex_);
        const auto ready = [&] { return stopping_ || !calls_.empty(); };
        if (connection.connected()) {
          changed_.wait_until(lock, next_heartbeat, ready);
        } else {
          changed_.wait(lock, ready);
        }
        if (stopping_) break;
        if (connection.connected() && Clock::now() >= next_heartbeat) {
          lock.unlock();
          connection.KeepAlive();
          next_heartbeat = Clock::now() + 2s;
          continue;
        }
        auto call = std::move(calls_.front());
        calls_.pop_front();
        lock.unlock();
        if (initialization_error) {
          call.result->Error("USB_CONTROL", *initialization_error);
          continue;
        }
        try {
          Handle(call, connection);
        } catch (const winrt::hresult_error& error) {
          call.result->Error("USB_CONTROL", winrt::to_string(error.message()));
        } catch (const std::exception& error) {
          call.result->Error("USB_CONTROL", error.what());
        }
      }
      connection.Close();
    }
    if (!initialization_error) winrt::uninit_apartment();
  }

  flutter::MethodChannel<EncodableValue> channel_;
  std::mutex mutex_;
  std::condition_variable changed_;
  std::deque<Call> calls_;
  bool stopping_ = false;
  std::thread worker_;
};

}  // namespace
}  // namespace fmlink_usb

void FmLinkUsbPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows = flutter::PluginRegistrarManager::GetInstance()
      ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows->AddPlugin(std::make_unique<fmlink_usb::UsbPlugin>(windows->messenger()));
}
