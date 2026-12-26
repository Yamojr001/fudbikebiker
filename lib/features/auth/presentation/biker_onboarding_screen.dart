import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:image_picker/image_picker.dart';
import '../domain/biker_auth_controller.dart';

class BikerOnboardingScreen extends ConsumerStatefulWidget {
  const BikerOnboardingScreen({super.key});

  @override
  ConsumerState<BikerOnboardingScreen> createState() => _BikerOnboardingScreenState();
}

class _BikerOnboardingScreenState extends ConsumerState<BikerOnboardingScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _plateCtrl = TextEditingController();
  final _ninCtrl = TextEditingController();

  Uint8List? _ninBytes;
  String? _ninFileName;
  Uint8List? _papersBytes;
  String? _papersFileName;
  VehicleType _vehicleType = VehicleType.motorcycle;
  String? _localError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _plateCtrl.dispose();
    _ninCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile({required bool isNin}) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      if (isNin) {
        _ninBytes = bytes;
        _ninFileName = file.name;
      } else {
        _papersBytes = bytes;
        _papersFileName = file.name;
      }
      _localError = null;
    });
  }

  void _submit() {
    if (_nameCtrl.text.trim().length < 2 ||
        _phoneCtrl.text.trim().length < 10 ||
        _plateCtrl.text.trim().length < 5 ||
        !RegExp(r'^\d{11}$').hasMatch(_ninCtrl.text.trim())) {
      setState(() => _localError = 'Fill in full name, phone, plate number, and 11-digit NIN.');
      return;
    }
    if (_ninBytes == null || _papersBytes == null) {
      setState(
        () => _localError =
            'Upload both your NIN photo and ${_vehicleType.label.toLowerCase()} papers photo.',
      );
      return;
    }
    ref.read(bikerAuthProvider.notifier).submitDocuments(
          vehicleType: _vehicleType,
          fullName: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          plateNumber: _plateCtrl.text.trim().toUpperCase(),
          ninNumber: _ninCtrl.text.trim(),
          ninBytes: _ninBytes!,
          ninFileName: _ninFileName ?? 'nin.jpg',
          papersBytes: _papersBytes!,
          papersFileName: _papersFileName ?? 'papers.jpg',
        );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(bikerAuthProvider);
    final error = _localError ?? auth.errorMessage;

    return Scaffold(
      backgroundColor: FudColors.background,
      appBar: AppBar(
        title: Text('Biker Verification', style: FudTypography.headlineSm()),
        actions: [
          TextButton.icon(
            onPressed: auth.isSubmitting
                ? null
                : () => ref.read(bikerAuthProvider.notifier).logout(),
            icon: const Icon(Icons.logout, size: 16, color: FudColors.danger),
            label: Text(
              'Sign Out',
              style: FudTypography.labelSm(color: FudColors.danger),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (auth.user?.email != null && auth.user!.email.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: FudColors.surface,
                  borderRadius: BorderRadius.circular(FudTheme.radiusSm),
                  border: Border.all(color: FudColors.outlineVariant),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.mail_outline, size: 15, color: FudColors.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Signed in as ${auth.user!.email}',
                        style: FudTypography.bodySm(),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: auth.isSubmitting
                          ? null
                          : () => ref.read(bikerAuthProvider.notifier).logout(),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        'Switch',
                        style: FudTypography.labelSm(color: FudColors.primary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            Text(
              'FUD Security Division reviews every motorcyclist before enabling dispatch.',
              style: FudTypography.bodySm(),
            ),
            const SizedBox(height: 14),
            if (error != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: FudColors.dangerContainer,
                  borderRadius: BorderRadius.circular(FudTheme.radiusMd),
                  border: Border.all(color: FudColors.danger),
                ),
                child: Text(error, style: FudTypography.bodySm(color: FudColors.onDangerContainer)),
              ),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Full Name', style: FudTypography.labelMd()),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(hintText: 'Sadiq Abubakar'),
                    ),
                    const SizedBox(height: 12),
                    Text('Phone Number', style: FudTypography.labelMd()),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(hintText: '080...'),
                    ),
                    const SizedBox(height: 12),
                    Text('Vehicle Type', style: FudTypography.labelMd()),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            selected: _vehicleType == VehicleType.motorcycle,
                            showCheckmark: false,
                            avatar: Icon(
                              Icons.two_wheeler,
                              size: 18,
                              color: _vehicleType == VehicleType.motorcycle
                                  ? FudColors.onPrimary
                                  : FudColors.primary,
                            ),
                            label: Text(
                              'Motorcycle',
                              style: FudTypography.labelMd(
                                color: _vehicleType == VehicleType.motorcycle
                                    ? FudColors.onPrimary
                                    : FudColors.onSurface,
                              ),
                            ),
                            selectedColor: FudColors.primary,
                            backgroundColor: FudColors.surfaceVariant,
                            onSelected: (_) =>
                                setState(() => _vehicleType = VehicleType.motorcycle),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChoiceChip(
                            selected: _vehicleType == VehicleType.tricycle,
                            showCheckmark: false,
                            avatar: Icon(
                              Icons.electric_rickshaw,
                              size: 18,
                              color: _vehicleType == VehicleType.tricycle
                                  ? FudColors.onPrimary
                                  : FudColors.primary,
                            ),
                            label: Text(
                              'Tricycle',
                              style: FudTypography.labelMd(
                                color: _vehicleType == VehicleType.tricycle
                                    ? FudColors.onPrimary
                                    : FudColors.onSurface,
                              ),
                            ),
                            selectedColor: FudColors.primary,
                            backgroundColor: FudColors.surfaceVariant,
                            onSelected: (_) =>
                                setState(() => _vehicleType = VehicleType.tricycle),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('${_vehicleType.label} Plate Number', style: FudTypography.labelMd()),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _plateCtrl,
                      decoration: const InputDecoration(hintText: 'JGW-412-QA'),
                    ),
                    const SizedBox(height: 12),
                    Text('11-Digit NIN', style: FudTypography.labelMd()),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _ninCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 11,
                      decoration: const InputDecoration(hintText: '11-digit National ID', counterText: ''),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _DocUploadTile(
              title: _ninFileName ?? 'Upload National ID (NIN) Slip',
              subtitle: _ninBytes != null ? 'Attached — tap to replace' : 'JPG or PNG, max 5MB',
              attached: _ninBytes != null,
              onTap: () => _pickFile(isNin: true),
            ),
            const SizedBox(height: 10),
            _DocUploadTile(
              title: _papersFileName ?? 'Upload ${_vehicleType.label} Plate & Papers',
              subtitle: _papersBytes != null ? 'Attached — tap to replace' : 'JPG or PNG, max 5MB',
              attached: _papersBytes != null,
              onTap: () => _pickFile(isNin: false),
            ),
            const SizedBox(height: 20),
            FudPrimaryButton(
              label: 'Submit for FUD Security Review',
              isLoading: auth.isSubmitting,
              onPressed: _submit,
            ),
          ],
        ),
      ),
    );
  }
}

class _DocUploadTile extends StatelessWidget {
  const _DocUploadTile({
    required this.title,
    required this.subtitle,
    required this.attached,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool attached;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FudTheme.radiusMd),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: attached ? FudColors.successContainer : FudColors.surfaceVariant,
          borderRadius: BorderRadius.circular(FudTheme.radiusMd),
          border: Border.all(color: FudColors.primary),
        ),
        child: Row(
          children: [
            Icon(
              attached ? Icons.check_circle : Icons.add_a_photo,
              color: FudColors.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: FudTypography.labelMd()),
                  Text(subtitle, style: FudTypography.bodySm()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
