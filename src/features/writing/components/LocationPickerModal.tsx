import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Modal, Platform, Pressable, StyleSheet, Text, View } from 'react-native';
import MapView, { Marker, type MapPressEvent } from 'react-native-maps';
import { getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import type { Coordinates } from '@/services/location';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import {
  confirmLocationSelection,
  createLocationPickerState,
  selectCurrentLocation,
  selectMapCoordinate,
  type LocationPickerState,
} from '@/features/writing/locationPickerState';

interface LocationPickerModalProps {
  readonly committedCoords?: Coordinates;
  readonly currentCoords?: Coordinates;
  readonly onCancel: () => void;
  readonly onConfirm: (coords: Coordinates, label: string) => void;
}

const formatLocationLabel = ({ latitude, longitude }: Coordinates): string => {
  const lat = latitude.toFixed(3);
  const lon = longitude.toFixed(3);
  return `${lat}°, ${lon}°`;
};

export const LocationPickerModal = ({
  committedCoords,
  currentCoords,
  onCancel,
  onConfirm,
}: LocationPickerModalProps) => {
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const mapRef = useRef<MapView | null>(null);
  const isMounted = useRef(false);
  const initialState = useMemo(
    () => createLocationPickerState({ committedCoords, currentCoords }),
    [committedCoords, currentCoords],
  );
  const [pickerState, setPickerState] = useState<LocationPickerState>(initialState);
  const [isLocating, setIsLocating] = useState(false);

  useEffect(() => {
    setPickerState(initialState);
    mapRef.current?.animateToRegion(initialState.region, 250);
  }, [initialState]);

  useEffect(() => {
    isMounted.current = true;
    return () => { isMounted.current = false; };
  }, []);

  const applySelection = useCallback((nextState: LocationPickerState) => {
    setPickerState(nextState);
    mapRef.current?.animateToRegion(nextState.region, 250);
  }, []);

  const handleMapPress = useCallback(
    (event: MapPressEvent) => {
      applySelection(selectMapCoordinate(pickerState, event.nativeEvent.coordinate));
    },
    [applySelection, pickerState],
  );

  const handleUseCurrentLocation = useCallback(async () => {
    setIsLocating(true);
    const position = await getCurrentPosition();
    if (!isMounted.current) return;
    setIsLocating(false);
    if (position) {
      applySelection(selectCurrentLocation(pickerState, position));
    }
  }, [applySelection, pickerState]);

  const handleConfirm = useCallback(async () => {
    const selectedCoords = confirmLocationSelection(pickerState);
    const resolvedLabel = await reverseGeocodeShort(selectedCoords);
    if (!isMounted.current) return;
    if (resolvedLabel === UNKNOWN_LOCATION_TOKEN || resolvedLabel === LOCATION_FAILED_TOKEN) {
      onConfirm(selectedCoords, formatLocationLabel(selectedCoords));
      return;
    }
    onConfirm(selectedCoords, resolvedLabel);
  }, [onConfirm, pickerState]);

  return (
    <Modal animationType="slide" presentationStyle="pageSheet" visible onRequestClose={onCancel}>
      <View style={[styles.container, { backgroundColor: colors.background }]}>
        <View style={[styles.header, { borderBottomColor: colors.border }]}>
          <Pressable accessibilityRole="button" onPress={onCancel} style={styles.headerButton}>
            <Text style={[styles.headerButtonText, { color: colors.mutedText }]}>{t('common.cancel')}</Text>
          </Pressable>
          <Text style={[styles.title, { color: colors.text }]}>{t('writing.location.pickerTitle')}</Text>
          <Pressable accessibilityRole="button" onPress={handleConfirm} style={styles.headerButton}>
            <Text style={[styles.headerButtonText, { color: colors.sidebarItemActiveBackground }]}>
              {t('common.confirm')}
            </Text>
          </Pressable>
        </View>
        {Platform.OS === 'ios' || Platform.OS === 'android' ? (
          <MapView
            ref={mapRef}
            initialRegion={pickerState.region}
            onPress={handleMapPress}
            showsCompass
            showsMyLocationButton
            showsUserLocation
            style={styles.map}
          >
            <Marker coordinate={pickerState.selectedCoords} />
          </MapView>
        ) : (
          <View style={[styles.mapFallback, { backgroundColor: mode === 'dark' ? '#0f172a' : '#e2e8f0' }]}>
            <Text style={[styles.fallbackText, { color: colors.text }]}>{formatLocationLabel(pickerState.selectedCoords)}</Text>
          </View>
        )}
        <View style={[styles.footer, { borderTopColor: colors.border, backgroundColor: colors.surface }]}>
          <Text style={[styles.coordsText, { color: colors.mutedText }]} selectable>
            {formatLocationLabel(pickerState.selectedCoords)}
          </Text>
          <Pressable
            accessibilityRole="button"
            disabled={isLocating}
            onPress={handleUseCurrentLocation}
            style={[styles.currentLocationButton, { backgroundColor: colors.sidebarItemActiveBackground }]}
          >
            <Text style={styles.currentLocationText}>
              {isLocating ? t('writing.location.locating') : t('writing.location.useCurrent')}
            </Text>
          </Pressable>
        </View>
      </View>
    </Modal>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  header: {
    minHeight: 56,
    borderBottomWidth: StyleSheet.hairlineWidth,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
  },
  headerButton: {
    minHeight: 44,
    minWidth: 72,
    alignItems: 'center',
    justifyContent: 'center',
  },
  headerButtonText: {
    fontSize: 16,
    fontWeight: '700',
  },
  title: {
    fontSize: 17,
    fontWeight: '800',
  },
  map: {
    flex: 1,
  },
  mapFallback: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  fallbackText: {
    fontSize: 18,
    fontWeight: '700',
  },
  footer: {
    borderTopWidth: StyleSheet.hairlineWidth,
    gap: 12,
    padding: 16,
  },
  coordsText: {
    fontSize: 13,
    fontVariant: ['tabular-nums'],
    textAlign: 'center',
  },
  currentLocationButton: {
    minHeight: 48,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: 14,
  },
  currentLocationText: {
    color: '#ffffff',
    fontSize: 16,
    fontWeight: '800',
  },
});
