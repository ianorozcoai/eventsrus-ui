import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../app/theme.dart';
import '../../../core/network/api_exception.dart';
import '../../auth/data/models/business_type.dart';
import '../../auth/state/auth_controller.dart';
import '../data/models/vendor_onboarding_request.dart';
import '../data/vendor_api.dart';
import 'widgets/multi_select_field.dart';

class VendorOnboardingScreen extends StatefulWidget {
  const VendorOnboardingScreen({super.key});

  @override
  State<VendorOnboardingScreen> createState() => _VendorOnboardingScreenState();
}

class _VendorOnboardingScreenState extends State<VendorOnboardingScreen> {
  final _formKey = GlobalKey<FormState>();

  final _businessNameController = TextEditingController();
  final _ownerNameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _contactEmailController = TextEditingController();
  final _phoneNumberController = TextEditingController();
  final _referralCodeController = TextEditingController();
  final _promoCodeController = TextEditingController();
  final _facebookPageUrlController = TextEditingController();

  // Backend requires at least one business type (`@NotEmpty
  // List<BusinessType> businessTypes`) - mirrors web's multi-select picker.
  Set<BusinessType> _businessTypes = {};
  bool _acceptedTerms = false;
  PlatformFile? _logo;

  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // Defaults Contact Email to the account's sign-in email, same as web -
    // still editable, just not blank for something every vendor already
    // has to hand.
    final email = context.read<AuthController>().email;
    if (email != null && email.isNotEmpty) {
      _contactEmailController.text = email;
    }
  }

  @override
  void dispose() {
    _businessNameController.dispose();
    _ownerNameController.dispose();
    _descriptionController.dispose();
    _contactEmailController.dispose();
    _phoneNumberController.dispose();
    _referralCodeController.dispose();
    _promoCodeController.dispose();
    _facebookPageUrlController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_businessTypes.isEmpty) {
      setState(() => _errorMessage = 'Select at least one business type.');
      return;
    }
    if (!_acceptedTerms) {
      setState(() => _errorMessage = 'You must accept the supplier terms of service.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final request = VendorOnboardingRequest(
      businessName: _businessNameController.text.trim(),
      businessTypes: _businessTypes.toList(),
      ownerName: _nullIfEmpty(_ownerNameController.text),
      description: _nullIfEmpty(_descriptionController.text),
      contactEmail: _nullIfEmpty(_contactEmailController.text),
      phoneNumber: _nullIfEmpty(_phoneNumberController.text),
      facebookPageUrl: _nullIfEmpty(_facebookPageUrlController.text),
      acceptedTerms: _acceptedTerms,
      referralCode: _nullIfEmpty(_referralCodeController.text),
      promoCode: _nullIfEmpty(_promoCodeController.text),
    );

    try {
      final vendorApi = context.read<VendorApi>();
      // Address, ID/selfie verification, and legal documents moved out of
      // onboarding to match web's simplified flow (onboarding.html hides
      // them and defers to Account Settings post-signup) - vendors fill
      // those in later via VendorSettingsScreen, which already supports all
      // three.
      final response = await vendorApi.becomeVendor(
        request: request,
        logo: _logo,
      );
      if (!mounted) return;
      await context.read<AuthController>().applyAuthResponse(response);
      if (!mounted) return;
      // Guarded: this screen is also reached directly as AuthGate's own
      // return value (a planner mid-vendor-onboarding, signupIntent vendor
      // but role not yet vendor - see AuthGate), where there's nothing on
      // the Navigator stack to pop. In that case AuthGate's own rebuild
      // (triggered by applyAuthResponse's notifyListeners, now role=vendor)
      // swaps this screen away on its own. When pushed from the "Become a
      // Vendor" button instead, popping still reveals the planner screen
      // beneath it as before.
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  String? _nullIfEmpty(String value) =>
      value.trim().isEmpty ? null : value.trim();

  /// A new supplier lands here straight after signing in, with no other screen to go back to: without this
  /// they could not sign out (for example after choosing the wrong Google account) until the form was finished.
  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text("You'll need to sign in again to continue."),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Log out')),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<AuthController>().logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        actions: [
          TextButton.icon(
            onPressed: _confirmLogout,
            icon: const Icon(Icons.logout),
            label: const Text('Log out'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _HeroHeader(
                    logo: _logo,
                    onLogoChanged: (file) => setState(() => _logo = file),
                  ),
                  const SizedBox(height: 24),
                  _SectionCard(
                    icon: Icons.storefront_outlined,
                    title: 'Business Info',
                    children: [
                      TextFormField(
                        controller: _businessNameController,
                        decoration: const InputDecoration(
                          labelText: 'Business Name',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                        validator: (value) =>
                            (value == null || value.trim().isEmpty)
                            ? 'Required'
                            : null,
                      ),
                      MultiSelectField<BusinessType>(
                        label: 'Business Type(s)',
                        options: BusinessType.values,
                        selected: _businessTypes,
                        itemLabel: (type) => type.label,
                        onChanged: (selected) =>
                            setState(() => _businessTypes = selected),
                      ),
                      TextFormField(
                        controller: _ownerNameController,
                        decoration: const InputDecoration(
                          labelText: 'Owner Name',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        // Backend requires this (`@NotBlank` on
                        // VendorOnboardingRequest.ownerName) - without this
                        // validator, submitting with it blank passes
                        // client-side validation and fails with a confusing
                        // server error instead.
                        validator: (value) =>
                            (value == null || value.trim().isEmpty)
                            ? 'Required'
                            : null,
                      ),
                      TextFormField(
                        controller: _descriptionController,
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          alignLabelWithHint: true,
                          prefixIcon: Icon(Icons.notes_outlined),
                        ),
                        maxLines: 3,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _SectionCard(
                    icon: Icons.card_giftcard_outlined,
                    title: 'Referral & Promo Codes (Optional)',
                    children: [
                      TextFormField(
                        controller: _referralCodeController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Referral Code',
                          helperText: 'Were you referred by another supplier? Enter their code here.',
                          prefixIcon: Icon(Icons.confirmation_number_outlined),
                        ),
                      ),
                      TextFormField(
                        controller: _promoCodeController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Promo Code',
                          helperText: 'Have a promo code? Enter it here. Optional.',
                          prefixIcon: Icon(Icons.local_offer_outlined),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _SectionCard(
                    icon: Icons.contact_mail_outlined,
                    title: 'Contact',
                    children: [
                      TextFormField(
                        controller: _contactEmailController,
                        decoration: const InputDecoration(
                          labelText: 'Contact Email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        // Backend requires this (`@NotBlank @Email` on
                        // VendorOnboardingRequest.contactEmail).
                        validator: (value) {
                          final trimmed = value?.trim() ?? '';
                          if (trimmed.isEmpty) return 'Required';
                          if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(trimmed)) {
                            return 'Enter a valid email address';
                          }
                          return null;
                        },
                      ),
                      TextFormField(
                        controller: _phoneNumberController,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                        keyboardType: TextInputType.phone,
                        // Backend requires this (`@NotBlank` on
                        // VendorOnboardingRequest.phoneNumber).
                        validator: (value) =>
                            (value == null || value.trim().isEmpty)
                            ? 'Required'
                            : null,
                      ),
                      TextFormField(
                        controller: _facebookPageUrlController,
                        decoration: const InputDecoration(
                          labelText: 'Facebook Page URL (Optional)',
                          hintText: 'https://facebook.com/yourbusiness',
                          prefixIcon: Icon(Icons.facebook_outlined),
                        ),
                        keyboardType: TextInputType.url,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  // Address, Identity Verification (ID/selfie), and Business
                  // Legal Documents were removed from here to match web's
                  // onboarding.html, which hides all three and defers them
                  // to Account Settings post-signup - see VendorSettingsScreen.
                  CheckboxListTile(
                    value: _acceptedTerms,
                    onChanged: (value) => setState(() => _acceptedTerms = value ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('I accept the supplier terms of service.'),
                  ),
                  const SizedBox(height: 8),
                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  FilledButton(
                    onPressed: _isSubmitting ? null : _submit,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_outline, size: 20),
                              SizedBox(width: 8),
                              Text('Submit Application'),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dark/orange hero card, independent of the (light) ambient theme by design
/// — matches the vendor's brand reference regardless of app theme.
class _HeroHeader extends StatelessWidget {
  final PlatformFile? logo;
  final ValueChanged<PlatformFile?> onLogoChanged;

  const _HeroHeader({required this.logo, required this.onLogoChanged});

  Future<void> _pickLogo() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result != null && result.files.isNotEmpty) {
      onLogoChanged(result.files.single);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A1530), kBrandBlack],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Become an EventsRUs Supplier',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                // No unconditional trial claim here on purpose - matches
                // web's onboarding.html, which doesn't promise a free trial
                // either. The backend itself starts every new supplier on a
                // short free trial (7 days by default, admin setting), or the
                // longer promo trial if the code below is valid
                // (VendorOnboardingRequest.promoCode); the paywall only
                // appears once that trial has run out.
                Text(
                  'Get discovered by thousands of event planners.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
                ),
                const SizedBox(height: 20),
                const Divider(color: Colors.white24, height: 1),
                const SizedBox(height: 16),
                const Wrap(
                  spacing: 24,
                  runSpacing: 8,
                  children: [
                    _HeroStat(
                      icon: Icons.bolt_outlined,
                      label: 'SETUP TIME',
                      value: 'About 5 minutes',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          InkWell(
            onTap: _pickLogo,
            customBorder: const CircleBorder(),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: logo?.bytes != null
                      ? Image.memory(logo!.bytes!, fit: BoxFit.cover)
                      : const Icon(
                          Icons.storefront,
                          size: 36,
                          color: kBrandBlack,
                        ),
                ),
                Positioned(
                  bottom: -2,
                  right: -2,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kBrandOrange,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(
                      Icons.camera_alt,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _HeroStat({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: Colors.white70),
        const SizedBox(width: 6),
        // Flexible + Text.rich (one Text, two spans) so this wraps/shrinks
        // on a narrow phone instead of overflowing - two plain Text widgets
        // in a MainAxisSize.min Row can't give way to each other.
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label: ',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                TextSpan(
                  text: value,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<Widget> children;

  const _SectionCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colorScheme.primaryContainer,
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < children.length; i++) ...[
              children[i],
              if (i != children.length - 1) const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}
