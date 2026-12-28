class OperativeLoreEntry {
  final String id;
  final int milestoneDepth;
  final int unlockCostBeans;
  final String title;
  final String text;

  const OperativeLoreEntry({
    required this.id,
    required this.milestoneDepth,
    required this.unlockCostBeans,
    required this.title,
    required this.text,
  });
}

class OperativeProfile {
  final String id; // op_01 .. op_05
  final String name;
  final String callsign;
  final String rarity;
  final String bio;
  final List<OperativeLoreEntry> logEntries;
  final List<String> debriefLines;
  final String perkTag;

  const OperativeProfile({
    required this.id,
    required this.name,
    required this.callsign,
    required this.rarity,
    required this.bio,
    required this.logEntries,
    required this.debriefLines,
    required this.perkTag,
  });
}

class OperativesCatalog {
  final List<OperativeProfile> operatives;

  const OperativesCatalog({required this.operatives});

  static const seeded = OperativesCatalog(
    operatives: [
      OperativeProfile(
        id: 'op_01',
        name: 'WITNESS',
        callsign: 'WITNESS_07',
        rarity: 'COMMON',
        bio: 'First operative assigned to the 2-Second Corridor split-decision grid.\nVeteran of the neon baseline calibration protocol.',
        logEntries: [
          OperativeLoreEntry(id: 'op_01_log_1', milestoneDepth: 5, unlockCostBeans: 100, title: 'LOG 01: BASELINE', text: 'Calibrated split-decision response under 1.4s threshold.'),
          OperativeLoreEntry(id: 'op_01_log_2', milestoneDepth: 15, unlockCostBeans: 300, title: 'LOG 02: DRIFT', text: 'Detected resonance anomalies in Sector 4 audio bus.'),
        ],
        debriefLines: [
          'Signal stable. Response verified.',
          'Memory trace secured within the 2-second window.',
        ],
        perkTag: 'BASELINE STABILITY +10%',
      ),
      OperativeProfile(
        id: 'op_02',
        name: 'CHROMA',
        callsign: 'CHROMA_12',
        rarity: 'RARE',
        bio: 'Color-frequency specialist specializing in chromatic stimulus parsing.\nBypasses visual noise filters instantly.',
        logEntries: [
          OperativeLoreEntry(id: 'op_02_log_1', milestoneDepth: 10, unlockCostBeans: 200, title: 'LOG 01: PRISM', text: 'Refracted optical interference across all spectral channels.'),
        ],
        debriefLines: [
          'Color match confirmed.',
          'The spectrum speaks clearly.',
        ],
        perkTag: 'COLOR READ ACCURACY +15%',
      ),
      OperativeProfile(
        id: 'op_03',
        name: 'GEOMETRY',
        callsign: 'GEOMETRY_04',
        rarity: 'RARE',
        bio: 'Spatial and topological auditor tuned to polygon thresholds.\nMaster of the Geometry Violet frequency set.',
        logEntries: [
          OperativeLoreEntry(id: 'op_03_log_1', milestoneDepth: 10, unlockCostBeans: 200, title: 'LOG 01: MESH', text: 'Mapped topological anomalies in the Quantum Vault.'),
        ],
        debriefLines: [
          'Form aligns with function.',
          'Geometry holds the line.',
        ],
        perkTag: 'SHAPE RESOLUTION +15%',
      ),
      OperativeProfile(
        id: 'op_04',
        name: 'VECTOR',
        callsign: 'VECTOR_09',
        rarity: 'EPIC',
        bio: 'Directional momentum tracker navigating high-velocity corridors.\nReads angular vectors before they manifest.',
        logEntries: [
          OperativeLoreEntry(id: 'op_04_log_1', milestoneDepth: 20, unlockCostBeans: 500, title: 'LOG 01: TRAJECTORY', text: 'Calculated slipstream vectors in the Event Horizon.'),
        ],
        debriefLines: [
          'Trajectory locked.',
          'Speed is secondary to precision.',
        ],
        perkTag: 'DIRECTION SPEED +20%',
      ),
      OperativeProfile(
        id: 'op_05',
        name: 'KINETIC',
        callsign: 'KINETIC_01',
        rarity: 'LEGENDARY',
        bio: 'Experimental pulse operative testing the absolute threshold of human reflex.\nOperates exclusively at zero-blink latency.',
        logEntries: [
          OperativeLoreEntry(id: 'op_05_log_1', milestoneDepth: 30, unlockCostBeans: 1000, title: 'LOG 01: PULSE', text: 'Achieved zero-blink synchronization across 50 consecutive runs.'),
        ],
        debriefLines: [
          'No hesitation.',
          'The corridor bends to the swift.',
        ],
        perkTag: 'ZERO-BLINK WINDOW +25%',
      ),
    ],
  );

  static OperativeProfile? profileFor(String id) {
    final normalized = id.startsWith('operative_')
        ? 'op_${id.substring(10)}'
        : id;
    try {
      return seeded.operatives.firstWhere((o) => o.id == normalized || o.id == id);
    } catch (_) {
      return null;
    }
  }

  static OperativesCatalog append(OperativesCatalog catalog, List<OperativeProfile> additional) {
    return OperativesCatalog(operatives: [...catalog.operatives, ...additional]);
  }
}
