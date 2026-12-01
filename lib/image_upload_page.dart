import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

class ImageUploadPage extends StatefulWidget {
  const ImageUploadPage({super.key});

  @override
  State<ImageUploadPage> createState() => _ImageUploadPageState();
}

class _ImageUploadPageState extends State<ImageUploadPage> {
  // Replace these values with your Cloudinary details
  // (or enter them directly in the fields on screen).
  static const defaultCloudName = 'YOUR_CLOUD_NAME';
  static const defaultUploadPreset = 'student_image_upload';

  final cloudNameController = TextEditingController(text: defaultCloudName);
  final uploadPresetController = TextEditingController(
    text: defaultUploadPreset,
  );
  final ImagePicker picker = ImagePicker();

  Uint8List? selectedBytes;
  String? selectedName;
  String? uploadedUrl;
  bool selecting = false;
  bool uploading = false;

  bool get busy => selecting || uploading;

  void showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> selectImage() async {
    if (busy) return;

    setState(() {
      selecting = true;
    });

    try {
      final XFile? image = await picker.pickImage(
        source: ImageSource.gallery,
      );

      if (image == null) return;

      final extension = image.name.split('.').last.toLowerCase();
      if (!['jpg', 'jpeg', 'png'].contains(extension)) {
        if (!mounted) return;
        showMessage('Select a JPG, JPEG, or PNG image.');
        return;
      }

      const maxBytes = 5 * 1024 * 1024;
      if (await image.length() > maxBytes) {
        if (!mounted) return;
        showMessage('Select an image smaller than 5 MB.');
        return;
      }

      final bytes = await image.readAsBytes();
      if (!mounted) return;

      setState(() {
        selectedBytes = bytes;
        selectedName = image.name;
        uploadedUrl = null;
      });
    } catch (_) {
      if (!mounted) return;
      showMessage('Unable to select the image.');
    } finally {
      if (mounted) {
        setState(() {
          selecting = false;
        });
      }
    }
  }

  Future<void> uploadImage() async {
    if (busy) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) {
      showMessage('Please log in before uploading.');
      return;
    }

    final bytes = selectedBytes;
    final filename = selectedName;

    if (bytes == null || filename == null) {
      showMessage('Select an image first.');
      return;
    }

    final cloudName = cloudNameController.text.trim();
    final uploadPreset = uploadPresetController.text.trim();

    if (cloudName.isEmpty || cloudName == 'YOUR_CLOUD_NAME') {
      showMessage('Enter your Cloudinary Cloud Name first.');
      return;
    }

    if (uploadPreset.isEmpty) {
      showMessage('Enter your Cloudinary Upload Preset first.');
      return;
    }

    setState(() {
      uploading = true;
    });

    final client = http.Client();

    try {
      final url = Uri.https(
        'api.cloudinary.com',
        '/v1_1/$cloudName/image/upload',
      );

      final request = http.MultipartRequest('POST', url);
      request.fields['upload_preset'] = uploadPreset;
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
        ),
      );

      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 60));

      if (response.statusCode != 200 && response.statusCode != 201) {
        String details = '';
        try {
          final errData = jsonDecode(response.body) as Map<String, dynamic>;
          final errMsg = (errData['error'] as Map<String, dynamic>?)?['message'];
          if (errMsg is String && errMsg.isNotEmpty) {
            details = ' ($errMsg)';
          }
        } catch (_) {}
        throw Exception(
          'Upload rejected (${response.statusCode})$details. '
          'Check your Cloud Name, preset, and file restrictions.',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final secureUrl = data['secure_url'];
      final publicId = data['public_id'];

      if (secureUrl is! String || secureUrl.isEmpty) {
        throw Exception('No image URL was returned.');
      }

      if (publicId is! String || publicId.isEmpty) {
        throw Exception('No public ID was returned.');
      }

      if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw Exception('The account changed during upload.');
      }

      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('uploads')
            .add({
          'imageUrl': secureUrl,
          'publicId': publicId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } on FirebaseException catch (error) {
        throw Exception(
          'The image reached Cloudinary, but its record '
          'could not be saved in Firestore (${error.code}). '
          'Check the database rules before uploading again.',
        );
      } catch (error) {
        throw Exception(
          'The image reached Cloudinary, but its record '
          'could not be saved in Firestore ($error). '
          'Check the database before uploading again.',
        );
      }

      if (!mounted) return;

      setState(() {
        uploadedUrl = secureUrl;
      });

      showMessage('Image uploaded and linked to your account!');
    } catch (error) {
      if (!mounted) return;
      showMessage('Upload did not complete: $error');
    } finally {
      client.close();
      if (mounted) {
        setState(() {
          uploading = false;
        });
      }
    }
  }

  Future<void> copyUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    showMessage('Image URL copied to clipboard!');
  }

  @override
  void dispose() {
    cloudNameController.dispose();
    uploadPresetController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloudinary Image Upload'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(
            Icons.cloud_upload,
            size: 80,
            color: Colors.indigo,
          ),
          const SizedBox(height: 16),
          const Text(
            'Upload Your Image',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Select a JPG or PNG image smaller than 5 MB.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Cloudinary Settings',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: cloudNameController,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Cloud Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: uploadPresetController,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Unsigned Upload Preset',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: busy ? null : selectImage,
            icon: const Icon(Icons.photo_library),
            label: Text(selecting ? 'Selecting...' : 'Select Image'),
          ),
          const SizedBox(height: 16),
          if (selectedBytes != null) ...[
            Text(
              selectedName!,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Image.memory(
              selectedBytes!,
              height: 220,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                return const SizedBox(
                  height: 120,
                  child: Center(
                    child: Text('Unable to preview this image.'),
                  ),
                );
              },
            ),
          ] else
            Container(
              height: 180,
              alignment: Alignment.center,
              color: Colors.grey.shade200,
              child: const Text('No image selected'),
            ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: busy || selectedBytes == null ? null : uploadImage,
            icon: const Icon(Icons.cloud_upload),
            label: Text(uploading ? 'Uploading...' : 'Upload Image'),
          ),
          if (uploading) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (uploadedUrl != null) ...[
            const SizedBox(height: 28),
            const Text(
              'Uploaded Image',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Image.network(
              uploadedUrl!,
              height: 220,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                return const Text(
                  'Image uploaded, but the preview could not be loaded.',
                );
              },
            ),
            const SizedBox(height: 16),
            const Text(
              'Cloudinary Image URL',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            SelectableText(uploadedUrl!),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => copyUrl(uploadedUrl!),
                icon: const Icon(Icons.copy),
                label: const Text('Copy URL'),
              ),
            ),
          ],
          if (user != null && !user.isAnonymous) ...[
            const SizedBox(height: 24),
            const Text(
              'Your Saved Uploads',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user.uid)
                  .collection('uploads')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text(
                    'Unable to load uploads. Check Firestore rules.',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const Text('No uploaded images yet.');
                }
                return Column(
                  children: docs.map((doc) {
                    final data = doc.data();
                    final url = data['imageUrl'] as String? ?? '';
                    final publicId = data['publicId'] as String? ?? '';
                    return Card(
                      key: ValueKey(doc.id),
                      child: ListTile(
                        leading: url.isNotEmpty
                            ? Image.network(
                                url,
                                width: 48,
                                height: 48,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.broken_image),
                              )
                            : const Icon(Icons.image),
                        title: Text(
                          publicId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: 'Copy URL',
                          icon: const Icon(Icons.copy),
                          onPressed: url.isNotEmpty ? () => copyUrl(url) : null,
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
