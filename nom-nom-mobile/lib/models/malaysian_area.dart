import 'package:google_maps_flutter/google_maps_flutter.dart';

class MalaysianArea {
  const MalaysianArea({
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  final String name;
  final double latitude;
  final double longitude;

  LatLng get location => LatLng(latitude, longitude);
}

const malaysianAreas = <MalaysianArea>[
  MalaysianArea(name: 'Sungai Buloh', latitude: 3.2076, longitude: 101.5806),
  MalaysianArea(name: 'Bandar Sunway', latitude: 3.0728, longitude: 101.6067),
  MalaysianArea(name: 'Subang Jaya', latitude: 3.0565, longitude: 101.5851),
  MalaysianArea(name: 'Petaling Jaya', latitude: 3.1073, longitude: 101.6067),
  MalaysianArea(name: 'Shah Alam', latitude: 3.0733, longitude: 101.5185),
  MalaysianArea(name: 'Puchong', latitude: 3.0327, longitude: 101.6187),
  MalaysianArea(name: 'Klang', latitude: 3.0449, longitude: 101.4456),
  MalaysianArea(name: 'Damansara', latitude: 3.1458, longitude: 101.6177),
  MalaysianArea(name: 'Kepong', latitude: 3.2171, longitude: 101.6375),
  MalaysianArea(name: 'Mont Kiara', latitude: 3.1691, longitude: 101.6525),
  MalaysianArea(name: 'Bangsar', latitude: 3.1296, longitude: 101.6789),
  MalaysianArea(name: 'Bukit Bintang', latitude: 3.1467, longitude: 101.7100),
  MalaysianArea(name: 'KLCC', latitude: 3.1579, longitude: 101.7123),
  MalaysianArea(name: 'Kuala Lumpur', latitude: 3.1390, longitude: 101.6869),
  MalaysianArea(name: 'Cheras', latitude: 3.0900, longitude: 101.7420),
  MalaysianArea(name: 'Sri Petaling', latitude: 3.0701, longitude: 101.6914),
  MalaysianArea(name: 'Setapak', latitude: 3.1909, longitude: 101.7044),
  MalaysianArea(name: 'Ampang', latitude: 3.1506, longitude: 101.7610),
  MalaysianArea(name: 'Kajang', latitude: 2.9935, longitude: 101.7874),
  MalaysianArea(name: 'Cyberjaya', latitude: 2.9227, longitude: 101.6552),
  MalaysianArea(name: 'Putrajaya', latitude: 2.9264, longitude: 101.6964),
  MalaysianArea(name: 'George Town', latitude: 5.4141, longitude: 100.3288),
  MalaysianArea(name: 'Bayan Lepas', latitude: 5.2977, longitude: 100.2767),
  MalaysianArea(name: 'Butterworth', latitude: 5.3991, longitude: 100.3638),
  MalaysianArea(name: 'Bukit Mertajam', latitude: 5.3630, longitude: 100.4667),
  MalaysianArea(name: 'Johor Bahru', latitude: 1.4927, longitude: 103.7414),
  MalaysianArea(name: 'Iskandar Puteri', latitude: 1.4195, longitude: 103.6318),
  MalaysianArea(name: 'Kulai', latitude: 1.6561, longitude: 103.6032),
  MalaysianArea(name: 'Batu Pahat', latitude: 1.8548, longitude: 102.9325),
  MalaysianArea(name: 'Muar', latitude: 2.0442, longitude: 102.5689),
  MalaysianArea(name: 'Ipoh', latitude: 4.5975, longitude: 101.0901),
  MalaysianArea(name: 'Taiping', latitude: 4.8512, longitude: 100.7419),
  MalaysianArea(name: 'Melaka City', latitude: 2.1896, longitude: 102.2501),
  MalaysianArea(name: 'Seremban', latitude: 2.7258, longitude: 101.9424),
  MalaysianArea(name: 'Port Dickson', latitude: 2.5225, longitude: 101.7959),
  MalaysianArea(name: 'Kuantan', latitude: 3.8077, longitude: 103.3260),
  MalaysianArea(name: 'Alor Setar', latitude: 6.1248, longitude: 100.3678),
  MalaysianArea(name: 'Sungai Petani', latitude: 5.6497, longitude: 100.4902),
  MalaysianArea(name: 'Kota Bharu', latitude: 6.1254, longitude: 102.2381),
  MalaysianArea(
    name: 'Kuala Terengganu',
    latitude: 5.3294,
    longitude: 103.1370,
  ),
  MalaysianArea(name: 'Kota Kinabalu', latitude: 5.9804, longitude: 116.0735),
  MalaysianArea(name: 'Sandakan', latitude: 5.8402, longitude: 118.1179),
  MalaysianArea(name: 'Tawau', latitude: 4.2440, longitude: 117.8912),
  MalaysianArea(name: 'Kuching', latitude: 1.5535, longitude: 110.3593),
  MalaysianArea(name: 'Miri', latitude: 4.3995, longitude: 113.9914),
  MalaysianArea(name: 'Sibu', latitude: 2.2873, longitude: 111.8306),
  MalaysianArea(name: 'Labuan', latitude: 5.2831, longitude: 115.2308),
];

MalaysianArea? findMalaysianArea(String name) {
  for (final area in malaysianAreas) {
    if (area.name == name) return area;
  }
  return null;
}