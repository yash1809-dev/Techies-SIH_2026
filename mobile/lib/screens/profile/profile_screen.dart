import 'package:flutter/material.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text(
          'Profile',
          style: TextStyle(
            color: Color(0xFF27421D),
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        child: Column(
          children: [
            const SizedBox(height: 12),

            // Profile Avatar with Camera Edit Badge
            Center(
              child: Stack(
                children: [
                  Container(
                    width: 100,
                    height: 100,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFFDCE9C7), // Light green circle avatar
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.person_outline,
                        size: 56,
                        color: Color(0xFF27421D),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 2,
                    right: 2,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF27421D),
                        border: Border.all(
                          color: const Color(0xFFF3F5EA),
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        Icons.camera_alt,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Farmer Title & Subtitle
            const Text(
              'Farmer',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF27421D),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Manage your information and preferences',
              style: TextStyle(fontSize: 13, color: Color(0xFF5A7250)),
            ),
            const SizedBox(height: 24),

            // User Information Category Section
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'User Information',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF27421D),
                ),
              ),
            ),
            const SizedBox(height: 10),

            _buildProfileInfoCard(
              icon: Icons.badge_outlined,
              title: 'User Name',
              subtitle: 'Placeholder Name',
            ),
            _buildProfileInfoCard(
              icon: Icons.location_on_outlined,
              title: 'Location',
              subtitle: 'Placeholder Location',
            ),
            _buildProfileInfoCard(
              icon: Icons.public,
              title: 'Preferred Language',
              subtitle: 'Placeholder Language',
            ),
            _buildProfileInfoCard(
              icon: Icons.eco_outlined,
              title: 'Fields / Plots',
              subtitle: 'Placeholder Field Info',
            ),

            const SizedBox(height: 20),

            // Edit Profile Button
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Edit Profile clicked'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF27421D),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                label: const Text(
                  'Edit Profile',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                icon: const Icon(Icons.edit_note, size: 20),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileInfoCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Card(
      color: const Color(0xFFFAFCF5),
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE2E9D4), width: 1),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: const Color(0xFFEAF1DB),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: const Color(0xFF27421D), size: 22),
        ),
        title: Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: Color(0xFF27421D),
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 13, color: Color(0xFF5A7250)),
        ),
        trailing: const Icon(Icons.chevron_right, color: Color(0xFF7A936A)),
        onTap: () {},
      ),
    );
  }
}
