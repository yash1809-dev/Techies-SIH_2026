import 'package:flutter/material.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // Profile avatar placeholder
          Center(
            child: CircleAvatar(
              radius: 40,
              backgroundColor:
                  Theme.of(context).colorScheme.primaryContainer,
              child: Icon(
                Icons.person_outline,
                size: 40,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(height: 24),

          // User Information placeholders
          Text(
            'User Information (Placeholder)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),

          const Card(
            child: ListTile(
              leading: Icon(Icons.badge_outlined),
              title: Text('User Name'),
              subtitle: Text('Placeholder Name'),
            ),
          ),
          const Card(
            child: ListTile(
              leading: Icon(Icons.location_on_outlined),
              title: Text('Location'),
              subtitle: Text('Placeholder Location'),
            ),
          ),
          const Card(
            child: ListTile(
              leading: Icon(Icons.language_outlined),
              title: Text('Preferred Language'),
              subtitle: Text('Placeholder Language'),
            ),
          ),
          const Card(
            child: ListTile(
              leading: Icon(Icons.grass_outlined),
              title: Text('Fields / Plots'),
              subtitle: Text('Placeholder Field Info'),
            ),
          ),
        ],
      ),
    );
  }
}
