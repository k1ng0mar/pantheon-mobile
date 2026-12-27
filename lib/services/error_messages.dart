/// Defined human error messaging: every known backend, provider and
/// network failure maps to a title, a cause in plain words, and the
/// next action that can actually fix it. Raw text stays available
/// behind Details, never as the headline.
class HumanError {
  final String title;
  final String cause;
  final String action;
  const HumanError(this.title, this.cause, this.action);

  String get line => '$title. $action';
}

HumanError describeError(Object e) {
  final raw = e.toString();
  final t = raw.toLowerCase();
  bool has(List<String> needles) => needles.any(t.contains);

  if (has([
    'provider_exhausted',
    'exhausted',
    'quota',
    'insufficient_quota',
    'billing',
    'credit balance'
  ])) {
    return const HumanError(
      'Provider out of capacity',
      'The provider account has no quota or credit left for this model.',
      'Switch model or provider, or top up the provider account.',
    );
  }
  if (has([
    'socketexception',
    'failed host lookup',
    'connection refused',
    'network is unreachable',
    'connection closed',
    'dns'
  ])) {
    return const HumanError(
      'Could not reach Pantheon',
      'The server address did not answer. The tunnel or network may be down.',
      'Check the connection, then reconnect.',
    );
  }
  if (has(['timeoutexception', 'timed out', 'timeout'])) {
    return const HumanError(
      'Pantheon took too long',
      'The request timed out before an answer came back.',
      'Retry. If it repeats, check the server is awake.',
    );
  }
  if (has([
    '401',
    'unauthorized',
    'invalid api key',
    'invalid_api_key',
    'authentication',
    'api key rejected',
    'incorrect api key'
  ])) {
    return const HumanError(
      'Key rejected',
      'The provider refused the saved API key.',
      'Check the key in Keys, then retry.',
    );
  }
  if (has(['host does not match', 'not an allowed dashboard host'])) {
    return const HumanError(
      'Server refused this hostname',
      'The dashboard does not accept requests arriving under this address.',
      'On the server, add this hostname to PANTHEON_DASHBOARD_TRUSTED_HOSTS, then restart the dashboard.',
    );
  }
  if (has(['403', 'forbidden', 'permission denied'])) {
    return const HumanError(
      'Not allowed',
      'The server refused this request.',
      'Check the token in Settings, or reconnect with a valid token, then retry.',
    );
  }
  if (has(['429', 'rate limit', 'rate_limited', 'too many requests'])) {
    return const HumanError(
      'Rate limited',
      'The provider asked for a pause.',
      'Wait a bit, then retry. A fallback model avoids the wait.',
    );
  }
  if (has([
    'model not found',
    'model_not_found',
    'does not exist',
    'model unavailable',
    'no such model'
  ])) {
    return const HumanError(
      'Model unavailable',
      'That model is not offered by the provider anymore.',
      'Pick another model, then retry.',
    );
  }
  if (has([
    'context_length',
    'context full',
    'context window',
    'maximum context',
    'too many tokens',
    'prompt is too long'
  ])) {
    return const HumanError(
      'Context full',
      'This conversation outgrew the model context window.',
      'Compact the context or start a new chat.',
    );
  }
  if (has([
    'approval denied',
    'approval_denied',
    'denied by user',
    'user denied'
  ])) {
    return const HumanError(
      'Approval denied',
      'The action was not approved, so it did not run.',
      'Approve it in Waiting if you want it to proceed.',
    );
  }
  if (has(['404', 'not found'])) {
    return const HumanError(
      'Not found',
      'That item no longer exists on the server.',
      'Refresh and try again.',
    );
  }
  if (has(['500', '502', '503', 'internal server'])) {
    return const HumanError(
      'Server error',
      'Pantheon hit an internal problem.',
      'Retry. Details below help if it keeps happening.',
    );
  }
  final cleaned = raw.replaceFirst(RegExp(r'^(Exception|Error): '), '').trim();
  return HumanError(
    'Something went wrong',
    cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned,
    'Retry, or open Details.',
  );
}
