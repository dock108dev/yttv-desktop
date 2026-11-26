# Prime Video adapter

The Prime Video `ProviderAdapter` recognizes `https://www.primevideo.com/detail/` followed by one 1–64 ASCII alphanumeric ID. The shared queue also accepts `https://www.amazon.com/gp/video/detail/` with the same ID format and an optional trailing slash for opening the native page. Both routes require plain detail links. The adapter only runs on the narrowly permitted `www.primevideo.com` origin.

Main-content identity and native readiness, Play/Pause, mute/volume/readback and ended remain unknown. Detail pages, previews, trailers, ads and unrelated episodes cannot authorize remote commands or queue consumption. The bridge key identifies the document session only. This package contains no qualified Prime DOM selectors and makes no successful playback claim. All controls return native attention without writes.

See [provider integration](../../docs/ARCHITECTURE.md#provider-integration) for current limitations. The [security document](../../docs/SECURITY.md#optional-prime-video-access) describes permission boundaries.
