# Programming

Install and enable Programming, then search for **JSON**, **JWT**, **URL**, **Base64**, **Time**, **Cron**, **Hash**, **UUID**, **Number Base**, **Identifier Case**, **Text Diff**, **Regular Expression**, **Random String**, or **QR** in the MacTools Launcher. Each tool opens its own window, and further programming tools are added the same way.

## JSON

Paste into the editor. The gutter shows line numbers and folds multiline objects and arrays in place. Folding changes only what is displayed. Copying all text still copies the complete source. Right-click a field or value to copy its JSON or path.

The editor checks JSON as you type. The first syntax error is underlined when it has a visible character and marked in the gutter. Click the message below the source to jump to the reported position.

Pasting into an empty editor or over the entire source formats valid JSON. A whole-document paste can also import YAML mappings and sequences, XML, URL query strings, and full URLs with query parameters. Paste into a smaller selection to insert text as written. A whole-document paste starting with an object or array is checked as JSON. To import a standalone flow-style YAML object or array, prefix it with a YAML document marker (`---`). Undo a paste conversion to restore the original text.

The toolbar formats and minifies JSON and converts it to XML, YAML, or TypeScript. YAML export requires unique object keys. Escape JSON wraps the source in a string. Unescape JSON decodes one layer of a top-level string and validates and formats the resulting JSON. You can copy conversion results from the result sheet or apply an escape or unescape result to the source. JSON input and generated results are limited to 5 MiB. Drafts remain in memory until MacTools quits or the plugin is disabled.

## JWT

Pasting a JWT or an authorization value beginning with `Bearer` into the token editor automatically decodes it. Selecting all and deleting the input also clears the decoded content.

The default **Fields** view shows each header and claim separately. Expand nested objects or arrays to inspect their formatted contents, or use the **Fields / JSON** switch beside **Edit and Encode** for selectable, syntax-highlighted JSON. Use the copy button beside a field to copy its value, or the section's copy button for the complete JSON document. Display and copy preserve the original JSON number tokens, including large identifiers and decimal notation.

Numeric `exp`, `nbf`, and `iat` claims include a local date and time with the time zone. An elapsed `exp` or a future `nbf` appears beside the algorithm as an informational status. The window labels the signature and claims as unverified. Encrypted JWE input produces an unsupported-format message.

Select **Edit and Encode** to carry the decoded header and claims into the encoder. You can edit and format both JSON objects. Set the header's `alg` to `HS256`, `HS384`, or `HS512`, enter the signing key as literal UTF-8 text, and select **Sign and Generate**. The algorithms require at least 32, 48, or 64 key bytes respectively. **Copy Token** copies the result. [HMAC key requirements](https://www.rfc-editor.org/rfc/rfc7518.html#section-3.2)

Inputs and generated tokens have a 256 KB limit. JWT handling stays local and discards input when the window closes. Switching between decoding and encoding clears the signing key. Copying places content on the system clipboard.

## URL

Search for URL in the Launcher. Type or paste text and the result updates immediately. **Parameter** matches `encodeURIComponent`: letters, digits, and `-_.!~*'()` stay, and spaces become `%20`. **Form** matches one browser form field: spaces become `+`. **Address** matches `encodeURI`, so a full link keeps `://`, `?`, `&`, `=`, and `#`.

Decoding accepts uppercase or lowercase hex and leaves characters that are already decoded. Plus signs become spaces only in Form mode. Pasting percent-encoded text into an empty field switches to Decode. Pasting a full address or a query string uses Address unless a mode was already chosen; Parameter and Form then offer to switch. One trailing newline on that paste is removed, and any further trailing newlines can still be removed without trimming other spaces. **Decode Again** unwraps one more layer when one remains. **Swap** exchanges the two sides and flips direction. Command-Return copies the result, and Command-Shift-Return swaps.

An incomplete percent sequence or invalid UTF-8 shows an error instead of a partial result. Text longer than 1 MB is not converted. Encoding and decoding stay on the device and are discarded when the window closes.

## Base64

Search for Base64 in the Launcher. Choose **Standard** or **URL**. Standard encoding keeps the trailing `=` characters. URL encoding uses `-` and `_` and omits the padding. Decoding accepts a missing pad and ignores spaces, tabs, and line breaks. Characters outside the selected alphabet, or a result that is not UTF-8 text, produce an error instead of a partial value.

Pasting Base64 into an empty field switches to Decode and drops one trailing newline. **Decode Again** unwraps one more layer when one remains. **Swap** exchanges the two sides and flips direction. Command-Return copies the result, and Command-Shift-Return swaps. Text longer than 1 MB is not converted. Encoding and decoding stay on the device and are discarded when the window closes.

## Time

Search for Time in the Launcher. Paste a Unix timestamp in seconds, milliseconds, microseconds, or nanoseconds, an ISO 8601 date, or a local date such as `2026-11-07 12:03:45`. A decimal number is read as seconds. Dates without a time zone use the Mac's current time zone, including its daylight-saving offset.

The window opens on the current time, then shows the local time, the local date, Unix seconds, Unix milliseconds, UTC, and ISO 8601. Command-1 through Command-6 copy those results. Conversion stays on the device and is discarded when the window closes.

## Cron

Search for Cron in the Launcher. Paste a standard 5-field expression such as `0 9 * * 1-5`, or a 6-field expression with seconds. The window shows a plain-language summary, a per-field breakdown, and the next run times in the Mac's current time zone. Common examples fill the input when the field is empty. Command-1 through Command-8 copy upcoming run times. Quartz-only markers such as `L`, `W`, `#`, and a year field are not supported. Parsing stays on the device and is discarded when the window closes.

## Hash

Search for Hash or 文本哈希 in the Launcher. Type or paste text to see MD5, SHA-1, SHA-224, SHA-256, SHA-384, SHA-512, SHA3-256, SHA3-512, and RIPEMD-160. Results use the text's UTF-8 bytes and update as you type. Switch between hexadecimal and Base64, or uppercase hexadecimal. Command-1 through Command-9 copy one result, and Command-Return copies every result.

Paste an existing digest into the compare field. A matching algorithm is highlighted. Spaces, colons, and a leading `0x` are ignored. A trailing newline changes the digest; remove it when a pasted value does not match. Text longer than 1 MB is not hashed.

Drop a file onto the window, or choose one, to hash that file instead of the text. The file is read in pieces and is not placed in the text field. The window shows the file name, its size, and the same digests. Clearing the file returns to text. Input and file paths stay on the device and are discarded when the window closes. MD5 and SHA-1 are for checksums, not password storage.

## Number Base

Search for Number Base or 进制转换 in the Launcher. Enter one non-negative integer. A value without a prefix is decimal, unless it contains the digits `a`–`f`, in which case it is hexadecimal, or `g`–`z`, in which case it is base 36. Prefixes `0x`, `0b`, and `0o` select hexadecimal, binary, and octal. Underscores are ignored. The window shows bases 2, 3, 4, 8, 10, 12, 16, 32, and 36 together. Binary, octal, and hexadecimal keep their prefixes. Command-1 through Command-9 copy those rows from top to bottom. Values above `18446744073709551615` are rejected. Conversion stays on the device and is discarded when the window closes.

## Identifier Case

Search for Identifier Case or 命名风格 in the Launcher. Put one identifier on each line. Words are split on spaces, underscores, hyphens, and camel-case boundaries, so `URLCodec` becomes `url_codec`. The window shows camelCase, PascalCase, snake_case, kebab-case, and CONSTANT_CASE. Command-1 through Command-5 copy those results. Blank lines stay blank. Text longer than 1 MB is not converted. Conversion stays on the device and is discarded when the window closes.

## Text Diff

Search for Text Diff or 文本对比 in the Launcher. Paste one text on each side. The window marks added and removed lines and keeps a little unchanged context around them. One trailing newline is not a difference. Each side is limited to 1 MB. A very large change is shown as one replacement, and only the first part of a huge result is listed. Comparison stays on the device and is discarded when the window closes.

## Regular Expression

Search for Regular Expression or 正则测试 in the Launcher. Enter a pattern and a sample. The window lists each match and its capture groups. An empty replacement field leaves the sample unchanged; a replacement such as `$1` previews the substituted text. Ignore Case and Dot Matches Newlines are optional. The sample is limited to 64 KB. After 100 matches, further matches are omitted and the replacement is not previewed. Matching stays on the device and is discarded when the window closes.

## Random String

Search for Random String or 随机串 in the Launcher. Choose hexadecimal, Base64, URL-safe Base64, or letters and numbers. Length is the number of characters in each result, from 1 to 128, and the window can show up to 20 values. Click a result to copy it, or copy the list. Command-R generates a new batch. The values are created on this Mac and discarded when the window closes.

## UUID

Search for UUID in the Launcher. The window opens with ten version-4 UUIDs. Choose NIL, MAX, or version 1, 3, 4, 5, 6, or 7. Versions 1, 4, 6, and 7 accept a count from 1 to 100. NIL, MAX, and versions 3 and 5 each produce one value, so the count control is hidden there. Versions 3 and 5 derive that UUID from a namespace and a name, so the same input always matches; DNS, URL, OID, and X.500 are built in. Versions 1 and 6 include a timestamp and a random node, version 6 sorts by time, and version 7 starts with the Unix time in milliseconds.

Click a result to copy it. The format menu switches lowercase, uppercase, no hyphens, braces, or a URN without changing those IDs. Command-1 through Command-0 copy the first ten results, Command-Shift-C copies the list, and Command-R generates a new batch. Switch to Inspect to paste a UUID and see its version, variant, and any time, clock sequence, or node it carries. Hyphens, compact hex, braces, and `urn:uuid:` are accepted. Generation and inspection stay on the device and are discarded when the window closes.

## QR Code

Search for QR or 二维码 in the Launcher. Type or paste text and the code updates immediately. Switch to Wi-Fi to encode a network name, password, and whether the network is hidden. WPA covers WPA2 and WPA3. Copy the image, save a PNG, or drag the code to the desktop or another app. Higher error correction survives damage and fits less text.

Switch to Read, then drop, paste, or open a picture. The window lists each code it finds. A web link can be opened, and a Wi-Fi code shows the network name and password. Text, Wi-Fi details, and pictures stay on this Mac and are discarded when the window closes.
