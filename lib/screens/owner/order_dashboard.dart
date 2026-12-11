String formatOrderDateTime(dynamic rawDate) {
  if (rawDate == null) return 'Unknown Date';
  final dt = DateTime.tryParse(rawDate.toString())?.toLocal();
  if (dt == null) return rawDate.toString();

  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  final day = dt.day.toString().padLeft(2, '0');
  final month = months[dt.month - 1];
  final year = dt.year;
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final minute = dt.minute.toString().padLeft(2, '0');
  final amPm = dt.hour >= 12 ? 'PM' : 'AM';

  return '$day $month $year, $hour12:$minute $amPm';
}

bool isSameDay(dynamic rawDate, DateTime selectedDay) {
  final dt = DateTime.tryParse(rawDate?.toString() ?? '')?.toLocal();
  if (dt == null) return false;
  return dt.year == selectedDay.year &&
      dt.month == selectedDay.month &&
      dt.day == selectedDay.day;
}