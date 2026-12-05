# Programming

Install and enable Programming, then search for **JSON**, **JWT**, **URL**, **Base64**, **Time**, **Cron**, **Hash**, **UUID**, **Number Base**, **Identifier Case**, **Text Diff**, **Regular Expression**, **Random String**, **Mock Data**, **Text Utilities**, **String Codec**, **SQL Formatter**, or **QR** in the MacTools Launcher. Each tool opens its own window. Placing a JWT, JSON value, URL, Cron expression, Unix timestamp, or Base64 text in the launcher can offer the matching tool. Choosing that result opens the tool with the launcher text filled in.

## Development environment

- **zsh Config** opens the zsh configuration editor. Its Automation permission is used when applying configuration through Terminal. Existing configuration files and backups remain in their original locations.
- **Xcode Cleanup** opens the cleanup window. **Xcode Cleanup · Scan** also starts a scan. Review candidates and confirm separately before deleting anything.
- **Apple Container** opens the container and virtual-machine workspace. This tool uses the separately installed Apple `container` CLI. Choose its terminal application in Programming preferences. Programming copies an existing Apple Container terminal choice when it first loads.

All three also have individual feature-panel entries. When switching from the standalone packages, enable Programming and check the new entries before uninstalling the old packages in MacTools Settings. Reassign any custom panel placements and shortcuts or workflows that pointed to the standalone Xcode scan action.

## JSON

Paste into the editor. The gutter shows line numbers and folds multiline objects and arrays in place. Folding changes only what is displayed. Copying all text still copies the complete source. Right-click a field or value to copy its JSON or path.

The editor checks JSON as you type. The first syntax error is underlined when it has a visible character and marked in the gutter. Click the message below the source to jump to the reported position.

Pasting into an empty editor or over the entire source formats valid JSON. A whole-document paste can also import YAML mappings and sequences, XML, URL query strings, and full URLs with query parameters. Paste into a smaller selection to insert text as written. A whole-document paste starting with an object or array is checked as JSON. To import a standalone flow-style YAML object or array, prefix it with a YAML document marker (`---`). Undo a paste conversion to restore the original text.

Choose **Extract Fields** in the toolbar to query the current source with JSONPath. Supported selectors are `$`, `.field`, `["field"]`, `['field']`, array indexes (including negative indexes), `[*]`, `.*`, `..field`, and `..*`. Filters, slices, and unions are rejected. Results are a JSON array; **One value per line** emits decoded strings or raw values for copying a list of IDs. Missing fields produce an empty result. Queries reject duplicate object keys and return at most 10,000 matches within the 5 MiB output limit.

The toolbar formats and minifies JSON and converts it to XML, YAML, or TypeScript. YAML export requires unique object keys. Escape JSON wraps the source in a string. Unescape JSON decodes one layer of a top-level string and validates and formats the resulting JSON. You can copy conversion results from the result sheet or apply an escape or unescape result to the source. JSON input and generated results are limited to 5 MiB. Drafts remain in memory until MacTools quits or the plugin is disabled.

## JWT

Pasting a JWT or an authorization value beginning with `Bearer` into the token editor automatically decodes it. Selecting all and deleting the input also clears the decoded content.

The default **Fields** view shows each header and claim separately. Expand nested objects or arrays to inspect their formatted contents, or use the **Fields / JSON** switch beside **Edit and Encode** for selectable, syntax-highlighted JSON. Use the copy button beside a field to copy its value, or the section's copy button for the complete JSON document. Display and copy preserve the original JSON number tokens, including large identifiers and decimal notation.

Numeric `exp`, `nbf`, and `iat` claims include a local date and time with the time zone. An elapsed `exp` or a future `nbf` appears beside the algorithm as an informational status. The window labels the signature and claims as unverified. Encrypted JWE input produces an unsupported-format message.

Select **Edit and Encode** to carry the decoded header and claims into the encoder. You can edit and format both JSON objects. Set the header's `alg` to `HS256`, `HS384`, or `HS512`, enter the signing key as literal UTF-8 text, and select **Sign and Generate**. The algorithms require at least 32, 48, or 64 key bytes respectively. **Copy Token** copies the result. [HMAC key requirements](https://www.rfc-editor.org/rfc/rfc7518.html#section-3.2)

Inputs and generated tokens have a 256 KB limit. JWT handling stays local and discards input when the window closes. Switching between decoding and encoding clears the signing key. Copying places content on the system clipboard.

## URL

Search for URL in the Launcher. Type or paste text and the result updates immediately. **Parameter** matches `encodeURIComponent`: letters, digits, and `-_.!~*'()` stay, and spaces become `%20`. **Form** matches one browser form field: spaces become `+`. **Address** matches `encodeURI`, so a full link keeps `://`, `?`, `&`, `=`, and `#`.

Choose **Edit Parameters** to view and edit a full URL or query string as ordered name/value rows. Add or remove rows, including repeated names and empty values. The equals checkbox distinguishes `flag` from `flag=`; entering a nonempty value always adds `=`. **Treat + as space** chooses form encoding; turn it off to preserve literal plus signs. Changing that option or the source reloads the table from the original input. Switching between the codec and parameter editor preserves table edits until the window closes. Regeneration preserves the address before `?` and the fragment, and normalizes percent-encoding in parameters. Malformed percent escapes and invalid UTF-8 produce an error. Input is limited to 1 MiB and 1,000 parameters.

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

Search for Text Diff or 文本对比 in the Launcher. Paste one text on each side. The window marks added and removed lines and keeps a little unchanged context around them. One trailing newline is not a difference. Each side is limited to 1 MB. A very large change is shown as one replacement, and only the first part of a huge result is listed. Choose **JSON Structure** to compare data while ignoring object key order, escaped string spelling, and equivalent decimal number notation. Arrays are compared by index; large numbers are compared without floating-point rounding. Each change shows its path and original/replacement values. Long values have a shortened preview and copy in full. Duplicate keys and invalid JSON produce errors. JSON mode accepts 5 MiB per side and up to 1,000 changes; exceeding a limit produces an error rather than a partial comparison.

Comparison stays on the device and is discarded when the window closes.

## Regular Expression

Search for Regular Expression or 正则测试 in the Launcher. Enter a pattern and a sample. The editor highlights matches in the sample, and the results list shows capture groups and zero-width matches. Turn on Replace to preview the result. Use `$1` to insert a capture group or leave the field blank to remove matches. Ignore Case and Dot Matches Newlines are optional. The sample is limited to 64 KB. After 100 matches, further matches are omitted and the replacement preview is unavailable. Matching stays on the device and the draft is discarded when the window closes.

## Random String

Search for Random String or 随机串 in the Launcher. Choose hexadecimal, Base64, URL-safe Base64, or letters and numbers. Length is the number of characters in each result, from 1 to 128, and the window can show up to 20 values. Click a result to copy it, or copy the list. Command-R generates a new batch. The values are created on this Mac and discarded when the window closes.

## Mock Data

Search for **Mock Data** or **模拟数据** in the Launcher. The window starts with one field of each type. Rename, remove, or add fields, then generate up to 500 records. Switch between JSON and CSV to view the same batch and press Command-Return to copy it.

Each record uses a Chinese name with a matching pinyin email address at `example.test`. Addresses and school names use the same mainland Chinese district as the identity number, with invented street and school names. Identity numbers follow GB 11643 with a district code, calendar date, sequence number, and checksum. Generation runs locally. Random phone and identity numbers can coincide with assigned numbers.

## UUID

Search for UUID in the Launcher. The window opens with ten version-4 UUIDs. Choose NIL, MAX, or version 1, 3, 4, 5, 6, or 7. Versions 1, 4, 6, and 7 accept a count from 1 to 100. NIL, MAX, and versions 3 and 5 each produce one value, so the count control is hidden there. Versions 3 and 5 derive that UUID from a namespace and a name, so the same input always matches; DNS, URL, OID, and X.500 are built in. Versions 1 and 6 include a timestamp and a random node, version 6 sorts by time, and version 7 starts with the Unix time in milliseconds.

Click a result to copy it. The format menu switches lowercase, uppercase, no hyphens, braces, or a URN without changing those IDs. Command-1 through Command-0 copy the first ten results, Command-Shift-C copies the list, and Command-R generates a new batch. Switch to Inspect to paste a UUID and see its version, variant, and any time, clock sequence, or node it carries. Hyphens, compact hex, braces, and `urn:uuid:` are accepted. Generation and inspection stay on the device and are discarded when the window closes.

## QR Code

Search for QR or 二维码 in the Launcher. Type or paste text and the code updates immediately. Switch to Wi-Fi to encode a network name, password, and whether the network is hidden. WPA covers WPA2 and WPA3. Copy the image, save a PNG, or drag the code to the desktop or another app. Higher error correction survives damage and fits less text.

Switch to Read, then drop, paste, or open a picture. The window lists each code it finds. A web link can be opened, and a Wi-Fi code shows the network name and password. Text, Wi-Fi details, and pictures stay on this Mac and are discarded when the window closes.

## Text Utilities

Split plain lists by line break, comma, or tab; trim surrounding whitespace, remove empty items, and deduplicate while preserving the first occurrence. Optional ascending/descending sorting uses literal UTF-8 text order, so numeric strings are not sorted as numbers. Add a prefix/suffix to each value, then join by line break or comma. **SQL IN** produces a parenthesized, single-quoted list with embedded quotes doubled. This prepares values for inspection and copying; application database calls should still use bound parameters. Comma splitting is a plain delimiter operation, not CSV parsing. Input is limited to 1 MiB and output to 5 MiB.

## String Codec

Escape or unescape JSON-style string contents without outer quotes. Decoding removes one layer, accepts the JSON escapes, and rejects malformed sequences or unpaired Unicode surrogates. **Encode Unicode** turns non-ASCII UTF-16 units into `\uXXXX`; **Decode Unicode** decodes those sequences while retaining other escape sequences. Supplementary characters round-trip as surrogate pairs.

HTML encoding escapes ampersands, angle brackets, and quotes. HTML decoding accepts semicolon-terminated HTML5 named references and decimal/hexadecimal numeric references. Unknown names remain as written; invalid numeric Unicode values produce an error. It decodes once, so `&amp;lt;` becomes `&lt;`. Input is limited to 1 MiB and output to 6 MiB.

## SQL Formatter

Choose MySQL or PostgreSQL and paste SQL. Formatting adds clause line breaks and indentation while preserving case and token content. Quoted strings/identifiers and comments remain intact, including MySQL backslash escapes, PostgreSQL escape strings, dollar-quoted strings, and nested block comments. Adjacent PostgreSQL string literals retain significant newlines. The formatter checks unterminated tokens and unbalanced parentheses; it does not validate SQL grammar or execute queries. Stored-program delimiter directives and mode-dependent MySQL quoting are outside its scope. Input is limited to 1 MiB and output to 5 MiB.

These new tools calculate in the background, discard superseded results, and support Command-Return to copy their text output. All source text and results remain local and are cleared when their window closes. The JSON editor retains its existing in-memory draft behavior.
