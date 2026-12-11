import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/customer_service.dart';
import '../auth/auth_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final CustomerService _customerService = CustomerService();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();

  List _savedAddresses = [];
  String? _avatarUrl;
  bool _isSaving = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _initProfile();
  }

  Future<void> _initProfile() async {
    final user = context.read<AuthProvider>().currentUser;
    if (user == null) return;

    _nameController.text = user.name;
    _phoneController.text = user.phone ?? '';

    try {
      final userData = await Supabase.instance.client
          .from('users')
          .select('profile_image_url, saved_addresses')
          .eq('user_id', user.userId)
          .maybeSingle();

      final rawList = (userData?['saved_addresses'] as List?) ?? [];
      final addresses = rawList.map((e) {
        final map = Map<String, dynamic>.from(e as Map);
        return {
          'label': (map['label'] ?? 'Address').toString(),
          'address': (map['address'] ?? '').toString(),
        };
      }).toList();

      if (mounted) {
        setState(() {
          _avatarUrl = userData?['profile_image_url']?.toString();
          _savedAddresses = addresses;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _pickAndUploadAvatar(String userId) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    setState(() => _isSaving = true);
    try {
      final Uint8List bytes = await picked.readAsBytes();
      final url = await _customerService.uploadCustomerAvatar(
        userId: userId,
        fileName: picked.name,
        fileBytes: bytes,
      );
      await _customerService.updateCustomerProfile(
        userId: userId,
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim(),
        profileImageUrl: url,
      );
      if (mounted) {
        setState(() => _avatarUrl = url);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile photo updated!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveProfile(String userId) async {
    if (_nameController.text.trim().isEmpty) return;
    setState(() => _isSaving = true);
    try {
      await _customerService.updateCustomerProfile(
        userId: userId,
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile details saved!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _showAddAddressDialog(String userId) async {
    final labelController = TextEditingController(text: 'Home');
    final addressController = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Delivery Address'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelController,
              decoration: const InputDecoration(
                labelText: 'Label (e.g. Home, Office, Hostel)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: addressController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Full Street Address & Postcode',
                hintText: 'e.g. No. 12, Jalan SS15/4, 47500 Subang Jaya',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF6B00),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final addr = addressController.text.trim();
              if (addr.isEmpty) return;

              final updated = [
                ..._savedAddresses,
                {
                  'label': labelController.text.trim().isEmpty
                      ? 'Address'
                      : labelController.text.trim(),
                  'address': addr,
                },
              ];

              await _customerService.saveCustomerAddresses(
                userId: userId,
                addresses: updated,
              );
              if (mounted) {
                setState(() => _savedAddresses = updated);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save Address'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final user = authProvider.currentUser;

    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('Please sign in to view your profile.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: const Color(0xFFFF6B00),
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 48,
                    backgroundColor: Colors.orange.shade100,
                    backgroundImage: (_avatarUrl != null &&
                        _avatarUrl!.isNotEmpty)
                        ? NetworkImage(_avatarUrl!)
                        : null,
                    child: (_avatarUrl == null || _avatarUrl!.isEmpty)
                        ? const Icon(Icons.person,
                        size: 48, color: Color(0xFFFF6B00))
                        : null,
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: const Color(0xFFFF6B00),
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.camera_alt,
                            size: 16, color: Colors.white),
                        onPressed: _isSaving
                            ? null
                            : () => _pickAndUploadAvatar(user.userId),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                user.email,
                style: const TextStyle(color: Colors.grey),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Full Name',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone Number',
                prefixIcon: Icon(Icons.phone_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF6B00),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed:
              _isSaving ? null : () => _saveProfile(user.userId),
              child: Text(_isSaving ? 'Saving...' : 'Save Profile'),
            ),
            const Divider(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Saved Delivery Addresses',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
                TextButton.icon(
                  onPressed: () => _showAddAddressDialog(user.userId),
                  icon: const Icon(Icons.add_location_alt,
                      color: Color(0xFFFF6B00)),
                  label: const Text(
                    'Add New',
                    style: TextStyle(color: Color(0xFFFF6B00)),
                  ),
                ),
              ],
            ),
            if (_savedAddresses.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'No saved addresses yet. Add one for faster checkout!',
                  style: TextStyle(color: Colors.grey),
                ),
              )
            else
              ..._savedAddresses.asMap().entries.map((entry) {
                final idx = entry.key;
                final item = entry.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.location_on,
                        color: Color(0xFFFF6B00)),
                    title: Text(
                      item['label'] ?? 'Address',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(item['address'] ?? ''),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline,
                          color: Colors.redAccent),
                      onPressed: () async {
                        final updated = List.from(
                            _savedAddresses)
                          ..removeAt(idx);
                        await _customerService.saveCustomerAddresses(
                          userId: user.userId,
                          addresses: updated,
                        );
                        setState(() => _savedAddresses = updated);
                      },
                    ),
                  ),
                );
              }),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: const BorderSide(color: Colors.red),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () async {
                await authProvider.logout();
                if (context.mounted) {
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(
                        builder: (_) => const AuthScreen()),
                        (_) => false,
                  );
                }
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sign Out'),
            ),
          ],
        ),
      ),
    );
  }
}