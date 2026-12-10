// Small read providers of the extras feature.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:attendance_alamin/data/repositories/structure_providers.dart';
import 'package:attendance_alamin/domain/models/batch.dart';

/// One batch by id (null when it does not exist).
final extraBatchProvider = StreamProvider.autoDispose.family<Batch?, String>(
    (Ref ref, String id) => ref.watch(batchesRepositoryProvider).watchById(id));

/// Every batch and tuition, archived ones included, in the teacher's order:
/// the batch choice of the attendance report.
final extraReportBatchesProvider = StreamProvider.autoDispose<List<Batch>>(
    (Ref ref) => ref.watch(batchesRepositoryProvider).watchAll(includeArchived: true));
