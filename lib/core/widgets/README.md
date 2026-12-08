# Core Widgets

Reusable UI components for the Sabi Wallet app.

## Directory Structure

```
lib/core/widgets/
├── sabi/                  # Sabi design system (controls, surfaces, payment,
│                          # PIN pad / PIN sheet, settings rows); barrel: sabi.dart
├── cards/                 # Cards (balance_card.dart)
├── inputs/                # Input widgets
├── amount_chips.dart      # Quick-amount chips
├── amount_display.dart    # Formatted amount display
├── amount_keypad.dart     # Numeric keypad for amount entry
├── step_indicator.dart    # Multi-step flow indicator
├── connectivity_banner.dart
├── widgets.dart           # Barrel for the top-level amount/step widgets
└── README.md              # This file
```

## Usage

```dart
// Sabi design system components
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

// Amount keypad/display/chips and step indicator
import 'package:sabi_wallet/core/widgets/widgets.dart';
```

The PIN confirmation sheet is not part of the `sabi.dart` barrel; import
`package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart` and call
`sabiConfirmPin(...)`.

## Contributing

When adding a widget, put it in the matching subdirectory, export it from the
relevant barrel file if it is meant for broad reuse, and update this README.
