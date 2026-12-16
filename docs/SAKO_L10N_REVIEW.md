# Sako strings that need native-speaker review

The Hausa (`app_ha.arb`), Yoruba (`app_yo.arb`), Igbo (`app_ig.arb`) and Nigerian Pidgin (`app_pcm.arb`) entries for the keys below are **English placeholders, not translations**. They are flagged `TODO(l10n)` in the ARB descriptions. Do not ship them to users as Hausa or Yoruba. Source text is `lib/l10n/app_en.arb`.

| Key | English |
|---|---|
| `sakoSendTitle` | Send by SMS |
| `sakoReceiveTitle` | Receive by SMS |
| `sakoBetaBanner` | Test mode. Test mints and small amounts only. |
| `sakoWarnTitle` | This is like cash in an envelope |
| `sakoWarnPlain` | Anyone who reads these texts can spend the ecash before the receiver does. |
| `sakoWarnCarrier` | Texts are not private. Phone companies and apps with SMS access can read them. |
| `sakoWarnNoUndo` | Once a text is sent you cannot take it back. |
| `sakoWarnMint` | Ecash is held by its mint. If the mint disappears, the ecash is lost. |
| `sakoAmountLabel` | Amount |
| `sakoPhoneLabel` | Receiver's phone number (optional) |
| `sakoPhoneHint` | +234... |
| `sakoModeSingle` | One text |
| `sakoModeParts` | Several |
| `sakoOfflineCheckTitle` | Let the receiver check it offline |
| `sakoOfflineCheckHint` | Adds proof that the mint signed it. Makes the text longer. |
| `sakoLimitNote` | Beta limit: {sats} sats per send. |
| `sakoLimitExceeded` | That is over the beta limit of {sats} sats. |
| `sakoSegments` | {count, plural, =1{This will be 1 text message.} other{This will be {count} text messages.}} |
| `sakoPrepare` | Prepare texts |
| `sakoRequestLabel` | Payment request (optional) |
| `sakoRequestHint` | Paste the receiver's creqA request. If it has a lock key, the ecash is locked to them. If not, it goes as a plain token. |
| `sakoUnderstandLockedBody` | The receiver's request has a lock key, so this ecash will be locked to them. Only their wallet can spend it, even if someone copies the texts. There is no refund: if they never take it, you cannot get it back. Send only small amounts to a request you trust. |
| `sakoLockedNote` | Locked to the receiver's key. Only their wallet can spend it. |
| `sakoBearerNote` | Not locked: there was no lock key from the receiver, so this is a plain token. Anyone who reads these texts can spend it. |
| `sakoUnderstandTitle` | Before you send |
| `sakoUnderstandBody` | You are about to make a plain ecash token and put it in a text. Send only small amounts to a number you trust, and ask the receiver to claim it right away. |
| `sakoUnderstandConfirm` | I understand, create the texts |
| `sakoSendPart` | Send part {n} of {total} |
| `sakoSendOne` | Send the text |
| `sakoDidYouSend` | Did you press Send in your SMS app? |
| `sakoYesSent` | Yes, I sent it |
| `sakoNotSent` | No, try again |
| `sakoCopy` | Copy |
| `sakoShare` | Share |
| `sakoCopyAll` | Copy all |
| `sakoShareAll` | Share all |
| `sakoAllSent` | All texts sent. Ask the receiver to claim the ecash. |
| `sakoDone` | Done |
| `sakoCancel` | Cancel |
| `sakoStopped` | Stopped. Anyone who already has a part can still claim it. |
| `sakoPartSent` | Sent |
| `sakoPartOpened` | Opened |
| `sakoPartWaiting` | Not sent |
| `sakoPaste` | Paste from clipboard |
| `sakoReceiveHint` | Paste the text you received, or open the link in it. |
| `sakoPartsProgress` | Have {have} of {total}. Missing: {missing}. |
| `sakoClaim` | Claim |
| `sakoKeepForLater` | Keep for later |
| `sakoClaimedSats` | Claimed {sats} sats. |
| `sakoWaitingTitle` | Waiting to be claimed |
| `sakoTryNow` | Try now |
| `sakoDelete` | Delete |
| `sakoMint` | Mint |
| `sakoWorth` | Worth (as the token says) |
| `sakoCheckedOffline` | Signed by the mint (checked offline) |
| `sakoNotChecked` | Not checked offline |
| `sakoCheckFailed` | Failed the offline check. Do not claim. |
| `sakoReceiveWarn` | Claim only from people you trust. Texts can be forged, and only the mint can say if ecash is still unspent. |
| `sakoUnknownMint` | This mint is not in your list. It will not be claimed until you add it. |
| `sakoStatusWaiting` | Waiting for a connection |
| `sakoStatusNeedsMint` | Its mint is not in your list |
| `sakoStatusBlocked` | Over the beta cap |
| `sakoStatusRejected` | Not valid |
| `sakoNothingYet` | Nothing waiting. |
| `sakoEntrySend` | Send by SMS |
| `sakoEntryReceive` | Receive by SMS |
