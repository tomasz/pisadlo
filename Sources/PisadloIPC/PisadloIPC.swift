// The app side of the wire protocol: `SocketServer` and `ClientConnection`.
// The client side (`Wire.connect`, `Wire.perform`) lives in PisadloWire, because the
// CLI must not link Dispatch or Foundation; it is re-exported here for tests.
@_exported import PisadloWire
