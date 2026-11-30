///|
pub fn transfer_error(
  kind : TransferErrorKind,
  message : String,
  status? : Int32,
  context? : TransferFailureContext,
) -> TransferError {
  TransferError(kind~, message~, status~, context~)
}

///|
pub fn failure_context(
  phase : TransferPhase,
  framing? : ResponseFraming,
  sent_bytes~ : Int64 = 0L,
  received_bytes~ : Int64 = 0L,
  committed_bytes~ : Int64 = 0L,
  write_outcome_uncertain~ : Bool = false,
) -> TransferFailureContext {
  {
    phase,
    framing,
    sent_bytes,
    received_bytes,
    committed_bytes,
    write_outcome_uncertain,
  }
}

///|
pub fn with_failure_context(
  error : TransferError,
  fallback : TransferFailureContext,
) -> TransferError {
  let TransferError(kind~, message~, status~, context~) = error
  TransferError(
    kind~,
    message~,
    status~,
    context=Some(context.unwrap_or(fallback)),
  )
}

///|
fn timeout_error(phase : String, timeout : Int32) -> TransferError {
  transfer_error(
    TimeoutFailure,
    "operation timed out after \{timeout} milliseconds during \{phase}",
  )
}

///|
pub fn response_body_failure(
  error : TransferError,
  framing : ResponseFraming,
  received_bytes~ : Int64,
  committed_bytes~ : Int64,
  write_outcome_uncertain? : Bool,
) -> TransferError {
  let TransferError(kind~, message~, status~, context~) = error
  if context is Some(context) && context.phase == ResponseBody {
    return TransferError(
      kind~,
      message~,
      status~,
      context=Some({
        ..context,
        received_bytes,
        committed_bytes,
        write_outcome_uncertain: context.write_outcome_uncertain ||
        write_outcome_uncertain.unwrap_or(kind == OutputFailure),
      }),
    )
  }
  with_failure_context(
    error,
    failure_context(
      ResponseBody,
      framing~,
      received_bytes~,
      committed_bytes~,
      write_outcome_uncertain=write_outcome_uncertain.unwrap_or(
        kind == OutputFailure,
      ),
    ),
  )
}
