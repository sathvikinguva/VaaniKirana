import 'package:flutter/material.dart';

import '../../models/order.dart';

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (status) {
      OrderStatus.PLACED => (Colors.blue, 'Placed'),
      OrderStatus.ACCEPTED => (Colors.indigo, 'Accepted'),
      OrderStatus.PREPARING => (Colors.orange, 'Preparing'),
      OrderStatus.READY => (Colors.teal, 'Ready'),
      OrderStatus.COMPLETED => (Colors.green, 'Completed'),
      OrderStatus.REJECTED => (Colors.red, 'Rejected'),
    };
    return Chip(
      label: Text(label, style: TextStyle(color: color.shade900, fontWeight: FontWeight.w600)),
      backgroundColor: color.shade50,
      side: BorderSide(color: color.shade200),
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Small coloured warning line used for price/availability uncertainty.
class WarningText extends StatelessWidget {
  const WarningText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline, size: 14, color: Colors.orange.shade800),
        const SizedBox(width: 4),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: Colors.orange.shade900))),
      ]),
    );
  }
}
