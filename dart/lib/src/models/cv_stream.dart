import 'device.dart';

typedef CvStreamReceipt = ({int lease, int freeFrames, int deviceUs});
typedef CvStreamStatus = ({
  CvStreamReceipt stream,
  int outputMask,
  int source,
  int ratio,
  int syncEpoch,
  int tickUs,
  int periodUs,
  int tick,
  int pulses,
  bool playing,
  int transport,
  int transportRevision,
  int transportUs,
  int songPosition,
});

CvStreamReceipt decodeCvStreamReceipt(Map<int, Object> body) => (
  lease: body[0] as int,
  freeFrames: body[1] as int,
  deviceUs: body[2] as int,
);

CvStreamStatus decodeCvStreamStatus(Map<int, Object> body) {
  validateFields(body, [
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    bool,
    int,
    int,
    int,
    int,
    int,
  ]);
  return (
    stream: decodeCvStreamReceipt(body),
    outputMask: body[15] as int,
    source: body[3] as int,
    ratio: body[4] as int,
    syncEpoch: body[5] as int,
    tickUs: body[6] as int,
    periodUs: body[7] as int,
    tick: (body[8] as int).toSigned(32),
    pulses: body[9] as int,
    playing: body[10] as bool,
    transport: body[11] as int,
    transportRevision: body[12] as int,
    transportUs: body[13] as int,
    songPosition: body[14] as int,
  );
}
