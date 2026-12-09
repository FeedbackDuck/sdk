# Contract

- **Wire contract:** `feedback.v2.schema.json` (report JSON) and the Worker's `contract/uploads.v2.schema.json` (upload request). The Worker repository owns both schemas.
- **Shared test vectors:** `vectors.json`. The iOS and Android SDKs read this file in unit tests. A vector that fails on one platform is a parity bug.

## `vectors.json`

- `version` is the vectors revision, not the wire version. Each request body still carries `"v": 2`.
- A string field may be a plain string or `{"repeat": s, "count": n}`, which means `s` repeated `n` times. Lengths are Unicode code points.
- `fixed` pins `appId`, `installId`, `reportId`, and `diagnostics` so encoded sizes and IDs match on both platforms.
- `validation` covers `FeedbackReport.make`. Byte fields (`screenshotBytes`, `audioBytes`, `audioDurationMs`, `videoBytes`, `videoDurationMs`) build the media before the call.
- `uploads.requests` gives the expected `POST /v2/uploads` `files` array for each media mix, in wire order, plus the report path, the report content type, and whether the report body carries `media`.
- `uploads.status` maps one `POST /v2/uploads` or one media `PUT` answer to a client result:
  - `request`: `uploads` or `put`.
  - `kind`: `ok`, `mediaUnavailable`, `rejected`, `disabled`, `retry`, `unexpected`, `putOk`, or `putReupload`.
  - `kinds` names the media kinds that the client asks for in the uploads request.
- `uploads.report` maps one `POST /v2/feedback` answer that names a media kind. `kind: "missing"` carries the `media` kind that the client must upload again.
- `status` covers the report answers that have no media kind.
- `prefilledIssue` and `draftLabel` cover the "Post with my GitHub account" link and the draft label.

## Rules

- The 16384-byte body cap covers the JSON report body alone. Media bytes never count.
- `POST /v2/uploads` answers one presigned PUT URL per kind. The client sends every `headers` entry except `content-length`, because the HTTP stack sets that.
- Upload URLs point at `<account>.r2.cloudflarestorage.com`, not at the endpoint host. Only `https` and `PUT` are accepted.
- Media kinds, caps, and content types:
  - `screenshot`: `image/jpeg`, 1 to 460800 bytes.
  - `audio`: `audio/mp4`, 1 to 524288 bytes.
  - `video`: `video/mp4`, 1 to 4194304 bytes.