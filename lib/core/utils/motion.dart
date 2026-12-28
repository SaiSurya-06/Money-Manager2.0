import 'package:flutter/widgets.dart';

/// Length of a screen's entrance animation: none when the device asks for
/// reduced motion, otherwise short so tabs appear promptly (#119).
Duration entranceDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300);
