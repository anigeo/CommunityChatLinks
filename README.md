# Community Chat Links

Share clickable WoW links with other addon users in a Battle.net Community chat tab. If you send **[Cell Keeper’s Claws] punch [Buzz Saw]**, your friend can click either item on that same row. Profession, recipe, quest, spell, and achievement links are also supported.

## Get started

1. Both players install the addon in `World of Warcraft/_forever_/Interface/AddOns/CommunityChatLinks/`. The folder should directly contain `CommunityChatLinks.toc`. This addon targets WoW Forever, interface 16001.
2. Both open **Settings → AddOns → Community Chat Links** and select the same Battle.net community. Use **Refresh** under **Connected players** and look for **Ready** beside the other player’s name.
3. In a regular WoW chat tab subscribed to that community, Shift-click a link into the message and send it normally. The receiving row may take a few seconds to become clickable. Both clients need compatible versions using the `CCL4` prefix, introduced in 0.9.0.

**Who receives the data?** Selecting a community enables automatic sharing for its channels. Messages containing supported links can send the links **and surrounding words** to ready addon peers throughout that community, including peers outside the individual stream. The receiver uses the author and message ID to match a row in its chat tab. Select **None** to stop sharing. Only one community can be selected at a time.

## Test with a friend

| Action | What to check on the receiving client |
| --- | --- |
| Click **Send test item** in Settings (item ID 19019). | A clickable item appears in General. This checks the Battle.net connection. |
| Focus **Share an item**, Shift-click an item or enter its ID, then click **Send**. | The General line opens the correct item tooltip. Try a crafted item to check its modifiers. |
| Send two different items with a word between them in your community tab. | Both links open on the original row, in order, with the word between them. This checks inline matching as well as delivery. |

If a peer stays offline or connecting, check the community selection, addon version, and **Connected players** on both clients. Discovery and sending pause during chat lockdown. If General works but the community row stays plain, use **Copy diagnostics** on both clients after one send. Press Command+C or Ctrl+C to copy the highlighted report. Compare the sender’s queued count with the receiver’s received and matched counts.

## Catch up after being offline

Community Chat Links 0.10.0 can cache a linked message you sent or successfully matched in live chat. Upgraded peers can serve their cached copies even when the original sender is offline. Each community keeps up to **256 linked messages for seven days**, measured from Blizzard’s original timestamp. Relaying does not extend that period.

Install **Community Chat History 1.3.0** on the client that wants clickable restored rows. History displays the ordinary message immediately. Links checks its local cache, then asks one ready cache-capable peer at a time for missing data. Keep the community selected on both clients. Other peers can cache and serve live links with Links alone. If no copy is available, the ordinary row stays readable. Catch-up is asynchronous and can take longer in a busy tab.

Older CCL4 clients still participate in live sharing. They do not answer cache requests. The addon checks the native message ID and original community member ID before applying a reply. A ready peer supplies the reconstruction; those identifiers do not authenticate the words or link targets supplied by that peer. Requests reveal the community message IDs you are looking up to participating peers.

## Working on the addon

The [manifest](CommunityChatLinks.toc) defines the load order. The Lua files share a private addon namespace.

| File | Responsibility |
| --- | --- |
| [Codec.lua](Codec.lua) | Validates item payloads and supported native hyperlinks, encodes templates, and reads older saved tokens. |
| [PeerRow.lua](PeerRow.lua) | Verifies the community message author, finds the matching row, and retries while the row or item name is loading. |
| [Cache.lua](Cache.lua) | Bounds stored entries, schedules missing-history requests, and validates and reassembles relay replies. |
| [Core.lua](Core.lua) | Handles startup and saved-variable migration, captures outgoing drafts, and binds confirmed sends to their server message IDs. Exposes optional history and live-formatting hooks. |
| [Transport.lua](Transport.lua) | Discovers peers, checks community membership, sends Battle.net packets, and reassembles fragments before asking the renderer to update a row. |
| [Settings.lua](Settings.lua) | Implements community selection, peer status, manual sharing, and copyable diagnostics. |

When changing the transport, preserve the association between **club, stream, message epoch, and position**. Two streams can contain identical text. When changing formatting, preserve the complete native target, including crafted-item data. Guard access to secret values and keep session-only name tokens out of saved drafts.

Run `luac -p` on each Lua file to check syntax. Exercise delivery with two logged-in clients using the tests above. A local preview can validate a tooltip, but only the receiving client can confirm delivery and placement. Account-wide settings and recent local drafts are in `CommunityChatLinksDB`; the legacy saved-variable entry in the manifest supports migration.
