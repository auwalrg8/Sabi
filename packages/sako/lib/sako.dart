/// Sako: send Cashu ecash by SMS.
///
/// A compact, lossless, GSM-7-safe text encoding of Cashu tokens (`cashuB`)
/// and NUT-18 payment requests, with numbered frames, checksums and
/// reassembly. Pure Dart: no network, no files, no SMS permissions.
///
/// ```dart
/// final msg = SakoEncoder().encodeToken(cashuBToken);
/// msg.frames;        // text(s) to put into the SMS app
/// msg.segmentCount;  // SMS segments this costs
///
/// final asm = SakoAssembler();
/// asm.add(incomingText);              // any order, duplicates ok
/// if (asm.isComplete) {
///   final token = asm.take() as SakoToken;
///   token.toCashuB();                 // standard token for the wallet
/// }
/// ```
///
/// Ecash is a bearer instrument and SMS is plaintext to the carrier: anyone
/// who reads a Sako message can try to claim the token first. See the README.
library;

export 'src/assembler.dart' show SakoAddResult, SakoAssembler, SakoProgress;
export 'src/cashu_token.dart'
    show
        CashuDleqView,
        CashuProofView,
        CashuTokenView,
        CashuTokens,
        parseCashuToken;
export 'src/dleq_result.dart'
    show
        SakoDleqResult,
        SakoDleqState,
        SakoKeysLookup,
        SakoProofVerifier,
        classifySakoDleq;
export 'src/encoder.dart' show SakoEncoder, SakoMessage, SakoMode, SakoOptions;
export 'src/errors.dart';
export 'src/frames.dart'
    show SakoFrame, SakoFrameScan, findSakoFrames, frameMagic, maxFrames;
export 'src/gsm7.dart' show Gsm7, SmsEncoding, SmsInfo;
export 'src/payload.dart'
    show
        SakoPayload,
        SakoPayloadType,
        SakoRequest,
        SakoToken,
        sakoPayloadVersion;
export 'src/payment_request.dart' show PaymentTransport, SakoPaymentRequest;
export 'src/sms_gateway.dart'
    show
        SakoIntentGateway,
        SakoSmsAppOpener,
        SakoSmsGateway,
        SakoSmsGatewayKind,
        SakoOutgoingText,
        SakoSmsSendResult,
        SakoSmsStatus;
export 'src/sms_gateway_http.dart'
    show
        SakoGatewayRequest,
        SakoGatewayResponse,
        SakoGatewayTransport,
        SakoHttpSmsGateway,
        SakoUpstream;
export 'src/spend_state.dart' show SakoNut07, SakoSpendState, SakoSpendSummary;
