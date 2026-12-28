class GearItem {
  final String id;
  final String name;
  final String slot; // 'optics', 'rig', 'fieldTag'
  final String setTag;
  final int starBeanPrice;
  final String perkLabel;

  const GearItem({
    required this.id,
    required this.name,
    required this.slot,
    required this.setTag,
    required this.starBeanPrice,
    required this.perkLabel,
  });
}

class GearCatalog {
  final List<GearItem> items;

  const GearCatalog({required this.items});

  static const seeded = GearCatalog(
    items: [
      GearItem(
        id: 'gear_optic_tac_glasses',
        name: 'Tac Glasses',
        slot: 'optics',
        setTag: 'Standard Issue',
        starBeanPrice: 150,
        perkLabel: 'Basic visual acuity +5%',
      ),
      GearItem(
        id: 'gear_optic_oracle_visor',
        name: 'Oracle Visor',
        slot: 'optics',
        setTag: 'Geometry Violet',
        starBeanPrice: 500,
        perkLabel: 'Enhanced violet resonance +20%',
      ),
      GearItem(
        id: 'gear_rig_comms_harness',
        name: 'Comms Harness',
        slot: 'rig',
        setTag: 'Standard Issue',
        starBeanPrice: 200,
        perkLabel: 'Audio cue clarity +10%',
      ),
      GearItem(
        id: 'gear_rig_warden_rig',
        name: 'Warden Rig',
        slot: 'rig',
        setTag: 'Geometry Violet',
        starBeanPrice: 600,
        perkLabel: 'Shield integrity buffer +1',
      ),
      GearItem(
        id: 'gear_tag_field_jacket',
        name: 'Field Jacket',
        slot: 'fieldTag',
        setTag: 'Standard Issue',
        starBeanPrice: 100,
        perkLabel: 'Endurance pacing +5%',
      ),
      GearItem(
        id: 'gear_tag_geometry_violet',
        name: 'Geometry Violet Shell',
        slot: 'fieldTag',
        setTag: 'Geometry Violet',
        starBeanPrice: 750,
        perkLabel: 'Full set resonance synergy',
      ),
    ],
  );

  List<GearItem> itemsForSlot(String slot) => items.where((i) => i.slot == slot).toList();
}
