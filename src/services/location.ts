import * as Location from 'expo-location';
import { Platform } from 'react-native';

export type Coordinates = {
  latitude: number;
  longitude: number;
};

export const requestLocationPermission = async () => {
  const { status } = await Location.requestForegroundPermissionsAsync();
  return status === Location.PermissionStatus.GRANTED;
};

export const getCurrentPosition = async () => {
  const granted = await requestLocationPermission();
  if (!granted) {
    return null;
  }

  try {
    const position = await Location.getCurrentPositionAsync({
      accuracy: Location.Accuracy.Balanced,
      mayShowUserSettingsDialog: Platform.OS === 'android',
    });

    return {
      latitude: position.coords.latitude,
      longitude: position.coords.longitude,
    } satisfies Coordinates;
  } catch (error) {
    console.warn('Failed to fetch current position', error);
    return null;
  }
};

export const reverseGeocode = async (coords: Coordinates) => {
  try {
    const results = await Location.reverseGeocodeAsync(coords);
    const first = results.at(0);
    if (!first) {
      return '알 수 없는 위치';
    }

    const parts = [first.region, first.city, first.subregion, first.streetNumber, first.street]
      .filter(Boolean)
      .map((part) => part?.toString().trim())
      .filter(Boolean);

    return parts.join(' ').trim() || '알 수 없는 위치';
  } catch (error) {
    console.warn('reverseGeocode failed', error);
    return '위치 확인 실패';
  }
};
export const reverseGeocodeShort = async (coords: Coordinates) => {
  try {
    const results = await Location.reverseGeocodeAsync(coords);
    const first = results.at(0);
    if (!first) {
      return '알 수 없는 위치';
    }

    const major = first.city || first.region || first.district || first.subregion || first.country || '';
    const minor = first.subLocality || first.subregion || first.district || first.street || '';
    const parts = [major, minor].filter(Boolean).map((part) => part.trim());
    return parts.join(' ') || major || '알 수 없는 위치';
  } catch (error) {
    console.warn('reverseGeocodeShort failed', error);
    return '위치 확인 실패';
  }
};

export const distanceInMeters = (a: Coordinates, b: Coordinates) => {
  const toRad = (value: number) => (value * Math.PI) / 180;
  const earthRadius = 6371000;

  const dLat = toRad(b.latitude - a.latitude);
  const dLon = toRad(b.longitude - a.longitude);

  const lat1 = toRad(a.latitude);
  const lat2 = toRad(b.latitude);

  const sinDLat = Math.sin(dLat / 2);
  const sinDLon = Math.sin(dLon / 2);

  const aCalc = sinDLat * sinDLat + sinDLon * sinDLon * Math.cos(lat1) * Math.cos(lat2);
  const c = 2 * Math.atan2(Math.sqrt(aCalc), Math.sqrt(1 - aCalc));
  return earthRadius * c;
};
